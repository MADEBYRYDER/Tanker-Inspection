-- Shared tables: structure, guards and helpers. Runs as the database owner.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

/* Every table in public has row-level security on, and the anonymous role can touch none. */
select is_empty(
  $$ select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity $$,
  'every table in public has row-level security on'
);
select is_empty(
  $$ select table_name, privilege_type from information_schema.role_table_grants
     where grantee = 'anon' and table_schema = 'public' $$,
  'the anonymous role has no privileges on any public table'
);
select is_empty(
  $$ select table_name, privilege_type from information_schema.role_table_grants
     where grantee = 'authenticated' and table_schema = 'public'
       and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER')
       and not (privilege_type = 'DELETE' and table_name in ('push_tokens', 'event_costs', 'completion_costs',
                                                           'component_notes', 'completion_notes')) $$,
  'signed-in users have no table-wide write privileges (only listed columns, plus deleting push tokens, costs and notes)'
);

select tables_are('public', array[
  'people', 'person_roles', 'roles', 'permissions', 'role_permissions', 'homes', 'home_private',
  'memberships', 'ownership_periods', 'invitations', 'transfers', 'home_stories',
  'notifications', 'push_tokens',
  'components', 'component_notes', 'documents', 'media', 'timeline_events', 'event_costs',
  'maintenance_completions', 'completion_costs', 'completion_notes', 'service_requests'
], 'the shared and record tables, and only those, are in public');

/* The rulebook is filled. */
select set_eq(
  $$ select role from public.roles $$,
  array['owner', 'admin', 'manager', 'member', 'viewer', 'professional'],
  'all six home roles exist'
);
select is((select count(*)::int from public.permissions), 14, 'fourteen permissions exist');
select is(
  (select count(*)::int from public.role_permissions where role = 'owner'),
  14,
  'the owner holds every permission'
);

/* Address matching: one building, one record. */
select is(
  app.address_key('412 Marsh Point Lane', '29464'),
  app.address_key('412 marsh point ln.', '29464-1234'),
  'spelling and ZIP+4 differences give the same address key'
);
select is(app.address_key('412 Marsh Point Lane', '29464'), '412 marsh point ln|29464', 'address key shape');
select is(app.address_key('412 Marsh Point Lane', null), null, 'no ZIP, no address key');
select is(app.address_key('', '29464'), null, 'no street, no address key');

insert into public.homes (id, address_line1, postal_code) values ('home_a', '412 Marsh Point Lane', '29464');
select throws_ok(
  $$ insert into public.homes (id, address_line1, postal_code) values ('home_b', '412 marsh point ln', '29464') $$,
  '23505', null,
  'a second home at the same address is refused'
);
update public.homes set deleted_at = now() where id = 'home_a';
select lives_ok(
  $$ insert into public.homes (id, address_line1, postal_code) values ('home_b', '412 marsh point ln', '29464') $$,
  'a deleted home no longer blocks its address'
);

/* Public ids. */
select matches((select public_id from public.homes where id = 'home_b'), '^DW-[0-9]{6}$', 'public ids look like DW-123456');
select is((select tenure from public.homes where id = 'home_b'), 1, 'a new home starts at tenure 1');

-- A public id a phone already used is skipped by the sequence.
insert into public.homes (id, public_id)
select 'home_c', 'DW-' || lpad((case when is_called then last_value + 1 else last_value end)::text, 6, '0')
from app.public_id_seq;
insert into public.homes (id) values ('home_d');
select isnt(
  (select public_id from public.homes where id = 'home_d'),
  (select public_id from public.homes where id = 'home_c'),
  'the next public id skips one a phone already took'
);
select throws_ok(
  $$ insert into public.homes (id, public_id) values ('home_e', 'DW-12') $$,
  '23514', null,
  'a malformed public id is refused'
);

/* updated_at is set by the database. */
update public.homes set updated_at = '2000-01-01' where id = 'home_b';
update public.homes set year_built = 1998 where id = 'home_b';
select ok((select updated_at > '2000-01-02' from public.homes where id = 'home_b'), 'updated_at moves on every change');

/* Ownership periods are append-only. */
insert into public.ownership_periods (id, home_id, owner_label, started_on)
values ('own_1', 'home_b', 'First owner', '2010-01-01');
select throws_ok(
  $$ insert into public.ownership_periods (home_id, owner_label, started_on) values ('home_b', 'Second', '2011-01-01') $$,
  '23505', null,
  'a home has at most one open ownership period'
);
select throws_ok(
  $$ update public.ownership_periods set started_on = '2009-01-01' where id = 'own_1' $$,
  '23514', null,
  'a period''s start date cannot be rewritten'
);
select throws_ok(
  $$ update public.ownership_periods set owner_label = 'Someone else' where id = 'own_1' $$,
  '23514', null,
  'a period''s owner cannot be rewritten'
);
select lives_ok(
  $$ update public.ownership_periods set ended_on = '2015-06-01' where id = 'own_1' $$,
  'an open period can be closed'
);
select throws_ok(
  $$ update public.ownership_periods set ended_on = '2016-06-01' where id = 'own_1' $$,
  '23514', null,
  'a closed period cannot be reopened or moved'
);
select throws_ok(
  $$ delete from public.ownership_periods where id = 'own_1' $$,
  '23514', null,
  'a period cannot be deleted while its home exists'
);
select lives_ok($$ delete from public.homes where id = 'home_b' $$, 'deleting a home removes its periods with it');
select is((select count(*)::int from public.ownership_periods where id = 'own_1'), 0, 'the period went with its home');

/* Memberships and invitations. */
insert into public.people (id, email, display_name) values ('per_x', 'x@dwella.test', 'X');
select throws_ok(
  $$ insert into public.memberships (home_id, person_id, role) values ('home_d', 'per_x', 'professional') $$,
  '23514', null,
  'professional access must have an expiry'
);
select throws_ok(
  $$ insert into public.memberships (home_id, person_id, role) values ('home_d', 'per_x', 'landlord') $$,
  '23503', null,
  'a membership role must be one of the known roles'
);
select throws_ok(
  $$ insert into public.invitations (home_id, email, display_name, role, token_hash, expires_at)
     values ('home_d', 'x@dwella.test', 'X', 'owner', repeat('a', 64), now() + interval '7 days') $$,
  '23514', null,
  'nobody is invited as owner; ownership is transferred'
);
select throws_ok(
  $$ insert into public.people (email) values ('Mixed@Dwella.test') $$,
  '23514', null,
  'emails are stored lower case'
);
select throws_ok(
  $$ insert into public.people (email) values ('x@dwella.test') $$,
  '23505', null,
  'one person per email'
);

select * from finish();
rollback;
