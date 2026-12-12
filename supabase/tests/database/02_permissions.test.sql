-- app.can(): every role can do exactly what its role allows on a home.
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

/* Exactly the role's permissions: no more, no fewer.
 * app.can() is compared with the rulebook for every permission at once.
 * (The rulebook itself is checked against src/core/account.ts by the unit tests.) */

select pg_temp.act_as('owner@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t1', permission) $$,
              $$ select permission from public.role_permissions where role = 'owner' $$,
              'owner: exactly the owner permissions');
reset role;

select pg_temp.act_as('admin@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t1', permission) $$,
              $$ select permission from public.role_permissions where role = 'admin' $$,
              'household admin: exactly the admin permissions');
reset role;

select pg_temp.act_as('manager@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t1', permission) $$,
              $$ select permission from public.role_permissions where role = 'manager' $$,
              'manager: exactly the manager permissions');
reset role;

select pg_temp.act_as('member@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t1', permission) $$,
              $$ select permission from public.role_permissions where role = 'member' $$,
              'member: exactly the member permissions');
reset role;

select pg_temp.act_as('viewer@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t1', permission) $$,
              $$ select permission from public.role_permissions where role = 'viewer' $$,
              'viewer: exactly the viewer permissions');
reset role;

select pg_temp.act_as('pro@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t1', permission) $$,
              $$ select permission from public.role_permissions where role = 'professional' $$,
              'professional with live access: exactly the professional permissions');
reset role;

select pg_temp.act_as('billing@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t1', permission) $$,
              $$ select permission from public.role_permissions where role = 'member'
                 union select unnest(array['view_billing', 'manage_billing', 'view_plan']) $$,
              'member with the billing-admin flag: member permissions plus the three billing ones');
reset role;

select pg_temp.act_as('stranger@dwella.test');
select set_eq($$ select permission from public.permissions where app.can('home_t2', permission) $$,
              $$ select permission from public.role_permissions where role = 'owner' $$,
              'stranger: owner of their own home');
reset role;

/* No access at all. */
select pg_temp.act_as('expired@dwella.test');
select is_empty($$ select permission from public.permissions where app.can('home_t1', permission) $$,
                'professional whose access expired: nothing');
reset role;

select pg_temp.act_as('pending@dwella.test');
select is_empty($$ select permission from public.permissions where app.can('home_t1', permission) $$,
                'invited member who has not accepted: nothing');
reset role;

select pg_temp.act_as('stranger@dwella.test');
select is_empty($$ select permission from public.permissions where app.can('home_t1', permission) $$,
                'stranger: nothing on someone else''s home');
reset role;

select pg_temp.act_as('invitee@dwella.test');
select is_empty($$ select permission from public.permissions where app.can('home_t1', permission) $$,
                'someone with an unaccepted invitation: nothing');
reset role;

select pg_temp.act_as('buyer@dwella.test');
select is_empty($$ select permission from public.permissions where app.can('home_t1', permission) $$,
                'buyer before the transfer is accepted: nothing');
reset role;

/* The lines worth defending, written out by hand (docs/DWELLA-BRIEF.md, "Roles"). */
select pg_temp.act_as('owner@dwella.test');
select ok(app.can('home_t1', 'transfer_property'), 'owner can sell the home');
select ok(app.can('home_t1', 'delete_property'), 'owner can delete the record');
select ok(not app.can('home_t1', 'fly'), 'an unknown permission is never granted');
reset role;

select pg_temp.act_as('admin@dwella.test');
select ok(app.can('home_t1', 'manage_members'), 'admin runs the household');
select ok(app.can('home_t1', 'view_plan'), 'admin sees the plan');
select ok(not app.can('home_t1', 'transfer_property'), 'admin cannot sell the home');
select ok(not app.can('home_t1', 'delete_property'), 'admin cannot delete the record');
select ok(not app.can('home_t1', 'view_billing'), 'admin cannot see the card or payment history');
select ok(not app.can('home_t1', 'manage_billing'), 'admin cannot cancel or change the plan');
reset role;

select pg_temp.act_as('manager@dwella.test');
select ok(app.can('home_t1', 'request_service'), 'manager books the work');
select ok(app.can('home_t1', 'view_benefits'), 'manager sees whether a Care visit is left');
select ok(not app.can('home_t1', 'view_costs'), 'manager never sees what the owner paid');
select ok(not app.can('home_t1', 'manage_members'), 'manager cannot add people');
select ok(not app.can('home_t1', 'view_plan'), 'manager does not see the plan price');
reset role;

select pg_temp.act_as('member@dwella.test');
select ok(app.can('home_t1', 'view_costs'), 'member sees costs');
select ok(not app.can('home_t1', 'edit_records'), 'member adds records but does not edit them');
select ok(not app.can('home_t1', 'manage_members'), 'member cannot add people');
reset role;

select pg_temp.act_as('viewer@dwella.test');
select ok(app.can('home_t1', 'view_record'), 'viewer reads the record');
select ok(not app.can('home_t1', 'view_costs'), 'viewer does not see costs');
select ok(not app.can('home_t1', 'add_records'), 'viewer is read-only');
reset role;

select pg_temp.act_as('pro@dwella.test');
select ok(app.can('home_t1', 'add_records'), 'professional adds the work they did');
select ok(not app.can('home_t1', 'view_costs'), 'professional does not see costs');
select ok(not app.can('home_t1', 'edit_records'), 'professional cannot edit the rest of the record');
reset role;

select pg_temp.act_as('billing@dwella.test');
select ok(app.can('home_t1', 'manage_billing'), 'billing admin holds the card');
select ok(not app.can('home_t1', 'transfer_property'), 'billing admin is not a step towards ownership');
select ok(not app.can('home_t1', 'manage_members'), 'billing admin does not manage the household');
reset role;

/* A deleted home grants nothing, even to its owner. */
update public.homes set deleted_at = now() where id = 'home_t2';
select pg_temp.act_as('stranger@dwella.test');
select ok(not app.can('home_t2', 'view_record'), 'a deleted home grants nothing');
reset role;

/* Nobody signed in. */
select set_config('request.jwt.claims', '', true);
select ok(not app.can('home_t1', 'view_record'), 'no login, no access');

select * from finish();
rollback;
