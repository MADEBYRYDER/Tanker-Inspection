-- The home record across a sale: costs, private entries, notes and files.
-- Step 3's "Done when": the buyer inherits transferable work and none of the
-- seller's costs or private entries, a manager sees no costs, and a private
-- invoice file is unreadable by the buyer.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

/* ---- Fixture ----
 *   home_r1 (tenure 1): owner, manager, member, viewer, pro (live access)
 *   home_r2: stranger's own home
 *   buyer: no access until the sale
 * The owner writes the record through the API role, so these inserts also
 * exercise the grants and policies.
 */
create function pg_temp.make_login(p_email text) returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
  values ('00000000-0000-0000-0000-000000000000', v, 'authenticated', 'authenticated', p_email, now(),
          jsonb_build_object('full_name', initcap(split_part(p_email, '@', 1))), now(), now());
  return v;
end
$f$;

create function pg_temp.act_as(p_email text) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end
$f$;

create function pg_temp.person(p_email text) returns text language sql as $f$
  select id from public.people where email = p_email
$f$;

select pg_temp.make_login(e || '@dwella.test')
from unnest(array['owner', 'manager', 'member', 'viewer', 'pro', 'buyer', 'stranger']) as e;

insert into public.homes (id, address_line1, city, state, postal_code, year_built)
values ('home_r1', '27 Tidewater Court', 'Charleston', 'SC', '29412', 2006),
       ('home_r2', '9 Cypress Row', 'Summerville', 'SC', '29485', 2011);

insert into public.memberships (home_id, person_id, role, relationship, display_name, expires_at)
select h, pg_temp.person(e || '@dwella.test'), r, rel, initcap(e), exp
from (values
  ('home_r1', 'owner',    'owner',        'owner',     null::timestamptz),
  ('home_r1', 'manager',  'manager',      'manager',   null),
  ('home_r1', 'member',   'member',       'household', null),
  ('home_r1', 'viewer',   'viewer',       'household', null),
  ('home_r1', 'pro',      'professional', null,        now() + interval '1 day'),
  ('home_r2', 'stranger', 'owner',        'owner',     null)
) as m(h, e, r, rel, exp);

-- The seller's record, written as the seller.
select pg_temp.act_as('owner@dwella.test');

insert into public.components (id, home_id, category, type, name, manufacturer, specs)
values ('cmp_furnace', 'home_r1', 'hvac', 'Gas furnace', 'Hall furnace', 'Carrier',
        '[{"key":"filter","label":"Filter size","value":"16x25x1","provenance":"documented"}]');
insert into public.component_notes (component_id, home_id, notes)
values ('cmp_furnace', 'home_r1', 'Rattles when the attic is hot. Seller''s own note.');

insert into public.documents (id, home_id, title, kind, storage_path, visibility)
values ('doc_invoice', 'home_r1', 'Furnace install invoice', 'invoice', 'home_r1/invoice.pdf', 'private'),
       ('doc_warranty', 'home_r1', 'Furnace warranty', 'warranty', 'home_r1/warranty.pdf', 'transferable');

insert into public.media (id, home_id, component_id, storage_path, role, visibility)
values ('med_nameplate', 'home_r1', 'cmp_furnace', 'home_r1/nameplate.jpg', 'nameplate', 'transferable'),
       ('med_claim', 'home_r1', null, 'home_r1/claim.jpg', 'issue', 'private');

insert into public.timeline_events (id, home_id, component_id, date, type, title, vendor, document_ids, visibility)
values ('evt_install', 'home_r1', 'cmp_furnace', '2024-10-02', 'installation', 'Furnace installed', 'Lowcountry Air',
        '{doc_invoice,doc_warranty}', 'transferable'),
       ('evt_claim', 'home_r1', null, '2025-02-11', 'issue', 'Insurance claim for the kitchen leak', null,
        '{}', 'private');
insert into public.event_costs (event_id, home_id, cost_cents)
values ('evt_install', 'home_r1', 1250000), ('evt_claim', 'home_r1', 480000);

insert into public.maintenance_completions (id, home_id, template_id, component_id, completed_on, performed_by)
values ('cpl_filter', 'home_r1', 'hvac_filter', 'cmp_furnace', '2025-03-01', 'diy');
insert into public.completion_costs (completion_id, home_id, cost_cents) values ('cpl_filter', 'home_r1', 2400);
insert into public.completion_notes (completion_id, home_id, notes) values ('cpl_filter', 'home_r1', 'Bought a 3-pack.');

reset role;

-- Rows only the server writes, and the files themselves.
insert into public.service_requests (id, home_id, title, problem_description, urgency, status)
values ('srq_leak', 'home_r1', 'Kitchen leak', 'Water under the sink after the dishwasher runs.', 'soon', 'submitted');

insert into storage.objects (bucket_id, name)
values ('home-files', 'home_r1/invoice.pdf'), ('home-files', 'home_r1/warranty.pdf'),
       ('home-files', 'home_r1/nameplate.jpg'), ('home-files', 'home_r1/claim.jpg'),
       ('uploads', pg_temp.person('owner@dwella.test') || '/scan.jpg');
/* ---- end of fixture ---- */

/* ---------------- The tenure stamp ---------------- */

select results_eq($$ select distinct tenure from public.timeline_events where home_id = 'home_r1' $$,
  $$ values (1) $$, 'rows written during the first ownership are stamped tenure 1');

select pg_temp.act_as('owner@dwella.test');
select throws_ok($$ insert into public.timeline_events (id, home_id, date, type, title, tenure)
                    values ('evt_forged', 'home_r1', '2025-01-01', 'service', 'Forged', 9) $$,
  '42501', null, 'the app cannot choose the tenure a row is stamped with');
select throws_ok($$ update public.timeline_events set home_id = 'home_r2' where id = 'evt_install' $$,
  '42501', null, 'the app cannot move a row to another home');
reset role;
select throws_ok($$ update public.timeline_events set tenure = 2 where id = 'evt_install' $$,
  '23514', null, 'not even the server can move a row to another tenure');

/* ---------------- Before the sale: who sees the money ---------------- */

select pg_temp.act_as('owner@dwella.test');
select is((select count(*)::int from public.event_costs), 2, 'owner sees both event costs');
select is((select count(*)::int from public.completion_costs), 1, 'owner sees the completion cost');
select is((select count(*)::int from public.timeline_events), 2, 'owner sees both entries, private included');
reset role;

select pg_temp.act_as('member@dwella.test');
select is((select count(*)::int from public.event_costs), 2, 'member (view_costs) sees the costs');
reset role;

select pg_temp.act_as('manager@dwella.test');
select is_empty($$ select * from public.event_costs $$, 'manager sees no event costs');
select is_empty($$ select * from public.completion_costs $$, 'manager sees no completion costs');
select is((select count(*)::int from public.timeline_events), 2, 'manager still sees the entries themselves');
select throws_ok($$ insert into public.event_costs (event_id, home_id, cost_cents) values ('evt_install', 'home_r1', 1) $$,
  '42501', null, 'manager cannot add a cost');
select lives_ok($$ insert into public.maintenance_completions (id, home_id, template_id, completed_on, performed_by)
                   values ('cpl_manager', 'home_r1', 'smoke_test', '2025-04-01', 'pro') $$,
  'manager can record a completed task (complete_tasks)');
reset role;

select pg_temp.act_as('viewer@dwella.test');
select is_empty($$ select * from public.event_costs $$, 'viewer sees no costs');
select is_empty($$ select * from public.completion_costs $$, 'viewer sees no completion costs');
select throws_ok($$ insert into public.components (id, home_id, category, type, name)
                    values ('cmp_viewer', 'home_r1', 'other', 'Thing', 'Thing') $$,
  '42501', null, 'viewer cannot add to the record');
reset role;

select pg_temp.act_as('pro@dwella.test');
select is_empty($$ select * from public.event_costs $$, 'professional sees no costs');
select lives_ok($$ insert into public.timeline_events (id, home_id, date, type, title, source)
                   values ('evt_pro', 'home_r1', '2025-05-01', 'service', 'Annual tune-up', 'contractor') $$,
  'professional can add an entry (add_records)');
select lives_ok($$ update public.timeline_events set title = 'Changed' where id = 'evt_install' $$,
  'professional''s edit runs without error');
reset role;
select is((select title from public.timeline_events where id = 'evt_install'), 'Furnace installed',
  '…but changes nothing: professionals lack edit_records');

select pg_temp.act_as('stranger@dwella.test');
select is_empty($$ select * from public.timeline_events $$, 'a stranger sees none of the record');
select is_empty($$ select name from storage.objects where bucket_id = 'home-files' $$, 'a stranger reads no files');
reset role;

/* ---------------- Before the sale: files follow their rows ---------------- */

select pg_temp.act_as('owner@dwella.test');
select set_eq($$ select name from storage.objects where bucket_id = 'home-files' $$,
  $$ values ('home_r1/invoice.pdf'), ('home_r1/warranty.pdf'), ('home_r1/nameplate.jpg'), ('home_r1/claim.jpg') $$,
  'owner reads every file of their record');
select is((select count(*)::int from storage.objects where bucket_id = 'uploads'), 1, 'owner reads their own uploads');
reset role;

select pg_temp.act_as('member@dwella.test');
select is_empty($$ select name from storage.objects where bucket_id = 'uploads' $$, 'nobody else reads someone''s uploads');
reset role;

/* ---------------- The sale ----------------
 * What accept_transfer (step 5) will do: one more tenure, the seller's
 * household leaves, the buyer becomes the owner.
 */
update public.homes set tenure = tenure + 1 where id = 'home_r1';
delete from public.memberships where home_id = 'home_r1';
insert into public.memberships (home_id, person_id, role, relationship, display_name)
values ('home_r1', pg_temp.person('buyer@dwella.test'), 'owner', 'owner', 'Buyer');

/* ---------------- After the sale: the buyer ---------------- */

select pg_temp.act_as('buyer@dwella.test');

select set_eq($$ select id from public.timeline_events $$, $$ values ('evt_install'), ('evt_pro') $$,
  'buyer inherits the transferable work, not the private entry');
select results_eq($$ select id from public.documents $$, $$ values ('doc_warranty') $$,
  'buyer inherits the warranty, not the private invoice');
select results_eq($$ select id from public.media $$, $$ values ('med_nameplate') $$,
  'buyer inherits the nameplate photo, not the private one');
select results_eq($$ select id from public.components $$, $$ values ('cmp_furnace') $$, 'buyer inherits the furnace');
select results_eq($$ select specs->0->>'value' from public.components $$, $$ values ('16x25x1') $$,
  'buyer inherits its specs');
select set_eq($$ select id from public.maintenance_completions $$, $$ values ('cpl_filter'), ('cpl_manager') $$,
  'buyer inherits the maintenance history');

select is_empty($$ select * from public.event_costs $$, 'buyer sees none of the seller''s event costs');
select is_empty($$ select * from public.completion_costs $$, 'buyer sees none of the seller''s completion costs');
select is_empty($$ select * from public.component_notes $$, 'buyer sees none of the seller''s component notes');
select is_empty($$ select * from public.completion_notes $$, 'buyer sees none of the seller''s completion notes');
select is_empty($$ select * from public.service_requests $$, 'buyer sees none of the seller''s service requests');

select is_empty($$ select name from storage.objects where name = 'home_r1/invoice.pdf' $$,
  'the private invoice file is unreadable by the buyer');
select set_eq($$ select name from storage.objects where bucket_id = 'home-files' $$,
  $$ values ('home_r1/warranty.pdf'), ('home_r1/nameplate.jpg') $$,
  'buyer reads exactly the files of the transferable record');
select is_empty($$ select name from storage.objects where bucket_id = 'uploads' $$, 'buyer cannot read the seller''s uploads');

-- The buyer cannot reach the seller's private rows to change them.
select lives_ok($$ update public.documents set visibility = 'transferable' where id = 'doc_invoice' $$,
  'buyer''s attempt to unhide the invoice runs without error');
reset role;
select is((select visibility from public.documents where id = 'doc_invoice'), 'private', '…but the invoice stays private');

-- The buyer's own costs, starting fresh.
select pg_temp.act_as('buyer@dwella.test');
select lives_ok($$ insert into public.event_costs (event_id, home_id, cost_cents) values ('evt_install', 'home_r1', 0) $$,
  'buyer can record their own cost on an inherited entry');
select results_eq($$ select tenure, cost_cents from public.event_costs $$, $$ values (2, 0::bigint) $$,
  'buyer sees only their own cost, stamped with the new tenure');
select lives_ok($$ insert into public.timeline_events (id, home_id, date, type, title, visibility)
                   values ('evt_buyer', 'home_r1', '2026-01-10', 'repair', 'Buyer''s private repair', 'private') $$,
  'buyer can add a private entry');
reset role;
select is((select tenure from public.timeline_events where id = 'evt_buyer'), 2, 'the buyer''s entry is stamped tenure 2');

/* ---------------- After the sale: the seller ---------------- */

select pg_temp.act_as('owner@dwella.test');
select is_empty($$ select * from public.timeline_events $$, 'the seller no longer sees the record');
select is_empty($$ select * from public.event_costs $$, 'the seller no longer sees any costs, their own included');
select is_empty($$ select name from storage.objects where bucket_id = 'home-files' $$, 'the seller no longer reads the files');
select is((select count(*)::int from storage.objects where bucket_id = 'uploads'), 1,
  'the seller keeps their own uploads folder');
reset role;

select * from finish();
rollback;
