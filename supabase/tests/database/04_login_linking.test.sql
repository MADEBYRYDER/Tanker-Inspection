-- Linking a verified login to its people row (app.link_person_to_login).
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

create function pg_temp.add_login(p_email text, p_verified boolean, p_meta jsonb default '{}'::jsonb)
returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
  values ('00000000-0000-0000-0000-000000000000', v, 'authenticated', 'authenticated', p_email,
          case when p_verified then now() end, p_meta, now(), now());
  return v;
end
$f$;

/* Google or Apple: the login arrives verified, and a people row appears with it. */
select pg_temp.add_login('dana@dwella.test', true, '{"full_name": "Dana Reyes"}');
select results_eq(
  $$ select email, display_name, auth_user_id is not null from public.people where email = 'dana@dwella.test' $$,
  $$ values ('dana@dwella.test', 'Dana Reyes', true) $$,
  'a verified sign-up creates a people row with the email and name'
);

/* Email code: Supabase creates the login when the code is sent, unverified. */
select pg_temp.add_login('lee@dwella.test', false);
select is_empty($$ select id from public.people where email = 'lee@dwella.test' $$,
  'asking for a code creates no people row');
update auth.users set email_confirmed_at = now() where email = 'lee@dwella.test';
select results_eq(
  $$ select display_name from public.people where email = 'lee@dwella.test' $$,
  $$ values ('lee') $$,
  'entering the code creates it, named from the address when no name was given'
);

/* A client a Keyward agent added before they ever signed in. */
insert into public.people (id, email, display_name) values ('per_client', 'casey@dwella.test', 'Casey (added by agent)');

select pg_temp.add_login('casey@dwella.test', false);
select is((select auth_user_id from public.people where id = 'per_client'), null,
  'someone merely asking for a code to that address does not claim the row');

update auth.users set email_confirmed_at = now() where email = 'casey@dwella.test';
select is(
  (select auth_user_id from public.people where id = 'per_client'),
  (select id from auth.users where email = 'casey@dwella.test'),
  'verifying the email links the login to the existing row'
);
select is((select count(*)::int from public.people where email = 'casey@dwella.test'), 1, 'and no duplicate person is made');
select is((select display_name from public.people where id = 'per_client'), 'Casey (added by agent)',
  'the existing row keeps what was already known about them');

/* Matching ignores capital letters. */
insert into public.people (id, email, display_name) values ('per_morgan', 'morgan@dwella.test', 'Morgan');
select pg_temp.add_login('Morgan@Dwella.TEST', true);
select is(
  (select auth_user_id from public.people where id = 'per_morgan'),
  (select id from auth.users where email = 'Morgan@Dwella.TEST'),
  'an email typed with capitals still links to the right person'
);

/* A verified email change keeps the copy current. */
update auth.users set email = 'dana.reyes@dwella.test' where email = 'dana@dwella.test';
select results_eq(
  $$ select email from public.people where display_name = 'Dana Reyes' $$,
  $$ values ('dana.reyes@dwella.test') $$,
  'a changed verified email updates the people row'
);

/* Verifying again changes nothing. */
update auth.users set email_confirmed_at = now() where email = 'lee@dwella.test';
select is((select count(*)::int from public.people where email = 'lee@dwella.test'), 1, 'a second verification adds no second row');

/* Matching uses the email only, never the name. */
insert into public.people (id, email, display_name) values ('per_alex', 'alex.one@dwella.test', 'Alex Kim');
select pg_temp.add_login('alex.two@dwella.test', true, '{"full_name": "Alex Kim"}');
select is((select auth_user_id from public.people where id = 'per_alex'), null,
  'a login with the same name but a different email is not linked');

select * from finish();
rollback;
