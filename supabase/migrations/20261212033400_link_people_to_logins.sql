-- Link each verified login to its people row.
--
-- Step 2 of docs/SUPABASE-PLAN.md ("Logins" → "The people row").
--
-- Runs when a login's email becomes verified: at sign-up for Google and Apple
-- (they arrive verified), and when an email code is entered for email sign-in
-- (Supabase creates the login unverified when the code is sent). Never before:
-- requesting a code for someone else's address must not claim their row.
--
--   1. The login already has a people row: keep its email copy current.
--   2. A people row with this email exists and has no login yet (a client a
--      Keyward agent added, an invited household member): link it.
--   3. Otherwise: create one.
--
-- Matching is on verified email only, never on name.
--
-- A failure here is logged and swallowed. Blocking someone's sign-in because a
-- profile row could not be written would be the worse outcome; the row can be
-- repaired, a refused sign-in loses the person.

create function app.link_person_to_login() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_email text := lower(new.email);
  v_person text;
  v_name text;
begin
  if new.email_confirmed_at is null or v_email is null or v_email = '' then
    return new;
  end if;

  begin
    select id into v_person from public.people where auth_user_id = new.id;

    if v_person is not null then
      update public.people
         set email = v_email
       where id = v_person
         and email is distinct from v_email
         and not exists (
           select 1 from public.people p
            where p.email = v_email and p.id <> v_person and p.deleted_at is null
         );
      return new;
    end if;

    update public.people
       set auth_user_id = new.id
     where id = (
       select id from public.people
        where email = v_email and auth_user_id is null and deleted_at is null
        limit 1
        for update
     )
    returning id into v_person;

    if v_person is not null then
      return new;
    end if;

    v_name := coalesce(
      nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''),
      nullif(btrim(new.raw_user_meta_data ->> 'name'), ''),
      split_part(v_email, '@', 1)
    );

    insert into public.people (auth_user_id, email, display_name)
    values (
      new.id,
      -- The address belongs to another person's row (an old copy after an
      -- email change): leave this one blank rather than fail.
      case when exists (select 1 from public.people where email = v_email and deleted_at is null)
           then null else v_email end,
      left(v_name, 120)
    );
  exception when others then
    raise warning 'link_person_to_login failed for login %: % (%)', new.id, sqlerrm, sqlstate;
  end;

  return new;
end
$$;

revoke all on function app.link_person_to_login() from public;

create trigger link_person_when_email_verified
  after insert or update of email, email_confirmed_at on auth.users
  for each row execute function app.link_person_to_login();
