-- Row-level security and grants on the shared tables, table by table and role by role.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

/* ---- Fixture: one home with someone in every role, and some outsiders ----
 * Logins are created verified, so the login trigger makes each people row.
 *   home_t1 (tenure 2, after one earlier sale), members:
 *     owner, admin, manager, member, viewer, pro (expires tomorrow),
 *     expired (pro, expired yesterday), billing (member + billing admin),
 *     pending (invited member, not yet accepted)
 *   home_t2: stranger's own home
 *   invitee: has an invitation to home_t1, no membership
 *   buyer: has a transfer of home_t1 offered, no membership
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

-- Act as a signed-in person. Call while acting as the database owner.
create function pg_temp.act_as(p_email text) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end
$f$;

select pg_temp.make_login(e || '@dwella.test')
from unnest(array['owner', 'admin', 'manager', 'member', 'viewer', 'pro', 'expired', 'billing',
                  'pending', 'stranger', 'invitee', 'buyer']) as e;

insert into public.homes (id, address_line1, city, state, postal_code, year_built, tenure)
values ('home_t1', '412 Marsh Point Lane', 'Mount Pleasant', 'SC', '29464', 1998, 2),
       ('home_t2', '18 Live Oak Lane', 'Summerville', 'SC', '29483', 2004, 1);

insert into public.memberships (home_id, person_id, role, relationship, display_name, billing_admin, expires_at, pending)
select h, (select id from public.people where email = e || '@dwella.test'), r, rel, initcap(e), ba, exp, pend
from (values
  ('home_t1', 'owner',    'owner',        'owner',     false, null::timestamptz,           false),
  ('home_t1', 'admin',    'admin',        'household', false, null,                        false),
  ('home_t1', 'manager',  'manager',      'manager',   false, null,                        false),
  ('home_t1', 'member',   'member',       'household', false, null,                        false),
  ('home_t1', 'viewer',   'viewer',       'household', false, null,                        false),
  ('home_t1', 'pro',      'professional', null,        false, now() + interval '1 day',    false),
  ('home_t1', 'expired',  'professional', null,        false, now() - interval '1 day',    false),
  ('home_t1', 'billing',  'member',       'household', true,  null,                        false),
  ('home_t1', 'pending',  'member',       'household', false, null,                        true),
  ('home_t2', 'stranger', 'owner',        'owner',     false, null,                        false)
) as m(h, e, r, rel, ba, exp, pend);

insert into public.home_private (home_id, tenure, nickname)
values ('home_t1', 1, 'The previous owner''s name for it'),
       ('home_t1', 2, 'Marsh Point'),
       ('home_t2', 1, 'Live Oak');

insert into public.ownership_periods (home_id, person_id, owner_label, started_on, ended_on)
values ('home_t1', null, 'Previous owner', '2012-03-01', '2024-06-14'),
       ('home_t1', (select id from public.people where email = 'owner@dwella.test'), 'Owner', '2024-06-14', null),
       ('home_t2', (select id from public.people where email = 'stranger@dwella.test'), 'Stranger', '2019-01-01', null);

insert into public.invitations (home_id, email, display_name, role, invited_by, token_hash, expires_at)
values ('home_t1', 'invitee@dwella.test', 'Invitee', 'member',
        (select id from public.people where email = 'owner@dwella.test'), repeat('a', 64), now() + interval '7 days');

insert into public.transfers (home_id, from_person_id, to_email, effective_on, token_hash, expires_at)
values ('home_t1', (select id from public.people where email = 'owner@dwella.test'), 'buyer@dwella.test',
        current_date + 30, repeat('b', 64), now() + interval '30 days');

insert into public.home_stories (home_id, written_by_person_id, welcome_note)
values ('home_t1', (select id from public.people where email = 'owner@dwella.test'), 'The third breaker runs the garage.');

insert into public.notifications (person_id, channel, template)
values ((select id from public.people where email = 'owner@dwella.test'), 'email', 'invitation_sent');

insert into public.push_tokens (person_id, token, platform)
values ((select id from public.people where email = 'owner@dwella.test'), 'ExponentPushToken[owner]', 'ios'),
       ((select id from public.people where email = 'member@dwella.test'), 'ExponentPushToken[member]', 'android');
/* ---- end of fixture ---- */

/* ---------------- Reading: who sees which rows ---------------- */

-- Homes: active members of home_t1 see it, and nobody sees a home they are not on.
select pg_temp.act_as('owner@dwella.test');
select results_eq($$ select id from public.homes $$, $$ values ('home_t1') $$, 'owner sees only their home');
reset role;
select pg_temp.act_as('admin@dwella.test');
select results_eq($$ select id from public.homes $$, $$ values ('home_t1') $$, 'admin sees the home');
reset role;
select pg_temp.act_as('manager@dwella.test');
select results_eq($$ select id from public.homes $$, $$ values ('home_t1') $$, 'manager sees the home');
reset role;
select pg_temp.act_as('member@dwella.test');
select results_eq($$ select id from public.homes $$, $$ values ('home_t1') $$, 'member sees the home');
reset role;
select pg_temp.act_as('viewer@dwella.test');
select results_eq($$ select id from public.homes $$, $$ values ('home_t1') $$, 'viewer sees the home');
reset role;
select pg_temp.act_as('pro@dwella.test');
select results_eq($$ select id from public.homes $$, $$ values ('home_t1') $$, 'professional with live access sees the home');
reset role;
select pg_temp.act_as('expired@dwella.test');
select is_empty($$ select id from public.homes $$, 'professional whose access expired sees no home');
reset role;
select pg_temp.act_as('pending@dwella.test');
select is_empty($$ select id from public.homes $$, 'unaccepted invitee member sees no home');
reset role;
select pg_temp.act_as('stranger@dwella.test');
select results_eq($$ select id from public.homes $$, $$ values ('home_t2') $$, 'stranger sees only their own home');
reset role;
select pg_temp.act_as('buyer@dwella.test');
select is_empty($$ select id from public.homes $$, 'buyer sees nothing before accepting the transfer');
reset role;

-- People: your own row, and nobody else's contact details.
select pg_temp.act_as('owner@dwella.test');
select results_eq($$ select email from public.people $$, $$ values ('owner@dwella.test') $$, 'owner sees only their own people row');
reset role;
select pg_temp.act_as('viewer@dwella.test');
select results_eq($$ select email from public.people $$, $$ values ('viewer@dwella.test') $$,
  'a household member does not see the others'' email or phone');
reset role;

-- Memberships: the household, plus your own even when it is not active.
select pg_temp.act_as('viewer@dwella.test');
select is((select count(*)::int from public.memberships), 9, 'a member sees the whole household of home_t1');
reset role;
select pg_temp.act_as('expired@dwella.test');
select results_eq($$ select role from public.memberships $$, $$ values ('professional') $$,
  'an expired professional sees only their own membership');
reset role;
select pg_temp.act_as('pending@dwella.test');
select results_eq($$ select pending from public.memberships $$, $$ values (true) $$,
  'an unaccepted invitee sees only their own pending membership');
reset role;
select pg_temp.act_as('stranger@dwella.test');
select results_eq($$ select home_id from public.memberships $$, $$ values ('home_t2') $$,
  'stranger sees only their own home''s household');
reset role;

-- Ownership history.
select pg_temp.act_as('viewer@dwella.test');
select is((select count(*)::int from public.ownership_periods), 2, 'members see the home''s ownership history');
reset role;
select pg_temp.act_as('buyer@dwella.test');
select is_empty($$ select id from public.ownership_periods $$, 'outsiders do not');
reset role;

-- This household's own details: current tenure only.
select pg_temp.act_as('owner@dwella.test');
select results_eq($$ select nickname from public.home_private $$, $$ values ('Marsh Point') $$,
  'the owner sees this tenure''s details and not the previous owner''s');
reset role;
select pg_temp.act_as('expired@dwella.test');
select is_empty($$ select nickname from public.home_private $$, 'no access, no private details');
reset role;

-- Invitations: the sender's side (manage_members) and the invited email.
select pg_temp.act_as('owner@dwella.test');
select is((select count(*)::int from public.invitations), 1, 'owner sees the household''s invitations');
reset role;
select pg_temp.act_as('admin@dwella.test');
select is((select count(*)::int from public.invitations), 1, 'admin (manage_members) sees them too');
reset role;
select pg_temp.act_as('member@dwella.test');
select is_empty($$ select id from public.invitations $$, 'a member without manage_members does not');
reset role;
select pg_temp.act_as('invitee@dwella.test');
select results_eq($$ select email from public.invitations $$, $$ values ('invitee@dwella.test') $$,
  'the invited person sees the invitation sent to their verified email');
reset role;
select pg_temp.act_as('stranger@dwella.test');
select is_empty($$ select id from public.invitations $$, 'a stranger sees none');
reset role;

-- Transfers: the seller (transfer_property) and the buyer's email.
select pg_temp.act_as('owner@dwella.test');
select is((select count(*)::int from public.transfers), 1, 'owner sees the pending transfer');
reset role;
select pg_temp.act_as('admin@dwella.test');
select is_empty($$ select id from public.transfers $$, 'admin (no transfer_property) does not');
reset role;
select pg_temp.act_as('buyer@dwella.test');
select results_eq($$ select to_email from public.transfers $$, $$ values ('buyer@dwella.test') $$,
  'the buyer sees the transfer offered to their verified email');
reset role;
select pg_temp.act_as('invitee@dwella.test');
select is_empty($$ select id from public.transfers $$, 'someone else does not');
reset role;

-- Home stories, push tokens, the rulebook, notifications.
select pg_temp.act_as('viewer@dwella.test');
select is((select count(*)::int from public.home_stories), 1, 'members read the home story');
reset role;
select pg_temp.act_as('stranger@dwella.test');
select is_empty($$ select id from public.home_stories $$, 'outsiders do not');
reset role;
select pg_temp.act_as('owner@dwella.test');
select results_eq($$ select token from public.push_tokens $$, $$ values ('ExponentPushToken[owner]') $$,
  'people see only their own push tokens');
select ok((select count(*) from public.role_permissions) > 0, 'the rulebook is readable');
select throws_ok($$ select * from public.notifications $$, '42501', null, 'the message queue is server-only');
reset role;

/* ---------------- Writing ---------------- */

-- Homes: edit_property may change the building's details; nothing else may.
select pg_temp.act_as('admin@dwella.test');
select lives_ok($$ update public.homes set year_built = 1997 where id = 'home_t1' $$, 'admin can edit the home');
reset role;
select is((select year_built from public.homes where id = 'home_t1'), 1997, 'the admin''s edit landed');

select pg_temp.act_as('manager@dwella.test');
update public.homes set year_built = 1950 where id = 'home_t1';
reset role;
select is((select year_built from public.homes where id = 'home_t1'), 1997, 'a manager''s edit to the home changes nothing');

select pg_temp.act_as('stranger@dwella.test');
update public.homes set year_built = 1950 where id = 'home_t1';
reset role;
select is((select year_built from public.homes where id = 'home_t1'), 1997, 'a stranger''s edit changes nothing');

select pg_temp.act_as('owner@dwella.test');
select throws_ok($$ update public.homes set tenure = 1 where id = 'home_t1' $$, '42501', null,
  'not even the owner can change the tenure directly');
select throws_ok($$ update public.homes set public_id = 'DW-999999' where id = 'home_t1' $$, '42501', null,
  'or the public id');
select throws_ok($$ insert into public.homes (id) values ('home_x') $$, '42501', null,
  'homes are created only through server functions');
select throws_ok($$ delete from public.homes where id = 'home_t1' $$, '42501', null,
  'homes are deleted only through server functions');
reset role;

-- People: your own name and contact details, never your email or someone else's row.
select pg_temp.act_as('member@dwella.test');
select lives_ok($$ update public.people set display_name = 'Sam', phone = '843-555-0100' $$, 'you can update your own name and phone');
select throws_ok($$ update public.people set email = 'someone@else.test' $$, '42501', null,
  'you cannot change the email copy; it follows the verified login');
reset role;
select is((select display_name from public.people where email = 'member@dwella.test'), 'Sam', 'the member''s own update landed');
select is((select count(*)::int from public.people where display_name = 'Sam'), 1, 'and touched only their own row');

-- Memberships and ownership: never written directly.
select pg_temp.act_as('owner@dwella.test');
select throws_ok(
  $$ insert into public.memberships (home_id, person_id, role)
     values ('home_t1', (select app.current_person_id()), 'viewer') $$,
  '42501', null, 'memberships are added only through server functions');
select throws_ok($$ update public.memberships set role = 'owner' $$, '42501', null,
  'no one can promote anyone directly');
select throws_ok($$ delete from public.memberships $$, '42501', null, 'or remove anyone directly');
select throws_ok(
  $$ insert into public.ownership_periods (home_id, owner_label, started_on) values ('home_t1', 'x', '2030-01-01') $$,
  '42501', null, 'ownership history is written only through server functions');
select throws_ok(
  $$ insert into public.invitations (home_id, email, display_name, role, token_hash, expires_at)
     values ('home_t1', 'a@b.test', 'A', 'viewer', repeat('c', 64), now()) $$,
  '42501', null, 'invitations are created only through server functions');
reset role;

-- This household's details: edit_property, current tenure only.
select pg_temp.act_as('owner@dwella.test');
select lives_ok($$ update public.home_private set nickname = 'Home' where home_id = 'home_t1' $$,
  'the owner can rename their home');
select throws_ok(
  $$ insert into public.home_private (home_id, tenure, nickname) values ('home_t1', 1, 'Rewriting history') $$,
  '42501', null, 'nobody can write into an earlier tenure');
reset role;
select is((select nickname from public.home_private where home_id = 'home_t1' and tenure = 1),
  'The previous owner''s name for it', 'the previous owner''s details were not touched by the rename');
select pg_temp.act_as('member@dwella.test');
update public.home_private set nickname = 'Not allowed' where home_id = 'home_t1';
reset role;
select is((select nickname from public.home_private where home_id = 'home_t1' and tenure = 2), 'Home',
  'a member (no edit_property) cannot rename the home');

-- Home stories: edit_records, written as yourself.
select pg_temp.act_as('manager@dwella.test');
select lives_ok($$ insert into public.home_stories (home_id, quirks) values ('home_t1', 'The back door sticks in August.') $$,
  'a manager (edit_records) can add to the home story');
reset role;
select is((select written_by_person_id from public.home_stories where quirks like 'The back door%'),
  (select id from public.people where email = 'manager@dwella.test'), 'the story is signed by whoever wrote it');
select pg_temp.act_as('member@dwella.test');
select throws_ok($$ insert into public.home_stories (home_id, quirks) values ('home_t1', 'x') $$, '42501', null,
  'a member (no edit_records) cannot');
reset role;
select pg_temp.act_as('owner@dwella.test');
select throws_ok(
  $$ insert into public.home_stories (home_id, quirks, written_by_person_id) values ('home_t1', 'x', 'per_someone') $$,
  '42501', null, 'nobody can sign a story as someone else');
reset role;

-- Push tokens: add and remove your own.
select pg_temp.act_as('viewer@dwella.test');
select lives_ok($$ insert into public.push_tokens (token, platform) values ('ExponentPushToken[viewer]', 'ios') $$,
  'you can register your own device');
select lives_ok($$ delete from public.push_tokens $$, 'and remove your own tokens');
reset role;
select is((select count(*)::int from public.push_tokens), 2, 'removing yours left everyone else''s alone');

/* ---------------- The anonymous role ---------------- */
set local role anon;
select throws_ok($$ select * from public.homes $$, '42501', null, 'a visitor who is not signed in can read nothing');
select throws_ok($$ select * from public.people $$, '42501', null, 'not even the people table');
reset role;

/* ---------------- A deleted home ---------------- */
update public.homes set deleted_at = now() where id = 'home_t2';
select pg_temp.act_as('stranger@dwella.test');
select is_empty($$ select id from public.homes $$, 'a deleted home disappears even for its owner');
reset role;

select * from finish();
rollback;
