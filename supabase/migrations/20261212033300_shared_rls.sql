-- Who may read and change the shared tables.
--
-- Step 2 of docs/SUPABASE-PLAN.md ("Permissions and row-level security").
--
-- Two locks on every table:
--   1. Grants say which columns the signed-in role may touch at all. Anything
--      not granted (a home's tenure, a person's email, every membership
--      column) can only change through server code.
--   2. Row-level security says which rows. Nothing is visible unless a policy
--      allows it.
-- The anonymous role gets nothing. Server code (service role) bypasses both.

/* -------------------------------------------------------------------------
 * Who is asking, and what may they do
 * ---------------------------------------------------------------------- */

-- The people row behind the current login.
create function app.current_person_id() returns text
language sql stable security definer set search_path = '' as $$
  select id from public.people where auth_user_id = auth.uid() and deleted_at is null
$$;

-- The current login's email, only once it has been verified.
create function app.current_email() returns text
language sql stable security definer set search_path = '' as $$
  select lower(email) from auth.users where id = auth.uid() and email_confirmed_at is not null
$$;

-- Mirrors permissionsFor() in src/core/account.ts: an active membership
-- (not pending, not expired) whose role holds the permission, plus the
-- billing-admin flag's three billing permissions. A deleted home grants nothing.
create function app.can(p_home text, p_permission text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.memberships m
    join public.homes h on h.id = m.home_id and h.deleted_at is null
    left join public.role_permissions rp on rp.role = m.role and rp.permission = p_permission
    where m.home_id = p_home
      and m.person_id = (select app.current_person_id())
      and not m.pending
      and (m.expires_at is null or m.expires_at > now())
      and (
        rp.permission is not null
        or (m.billing_admin and p_permission in ('view_billing', 'manage_billing', 'view_plan'))
      )
  )
$$;

-- The home's current tenure. Private rows from an earlier tenure stay hidden.
create function app.current_tenure(p_home text) returns integer
language sql stable security definer set search_path = '' as $$
  select tenure from public.homes where id = p_home
$$;

grant usage on schema app to authenticated, service_role;
revoke all on all functions in schema app from public;
-- address_key is recomputed when an owner edits a home's address, so the
-- signed-in role runs it too. It only reshapes text.
grant execute on function app.current_person_id(), app.current_email(), app.can(text, text),
  app.current_tenure(text), app.new_id(text), app.address_key(text, text) to authenticated, service_role;
grant execute on function app.next_public_id() to service_role;

/* -------------------------------------------------------------------------
 * Start from nothing
 * ---------------------------------------------------------------------- */

revoke all on public.people, public.person_roles, public.roles, public.permissions,
  public.role_permissions, public.homes, public.home_private, public.memberships,
  public.ownership_periods, public.invitations, public.transfers, public.home_stories,
  public.notifications, public.push_tokens
  from anon, authenticated;

grant all on public.people, public.person_roles, public.roles, public.permissions,
  public.role_permissions, public.homes, public.home_private, public.memberships,
  public.ownership_periods, public.invitations, public.transfers, public.home_stories,
  public.notifications, public.push_tokens
  to service_role;

alter table public.people enable row level security;
alter table public.person_roles enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.homes enable row level security;
alter table public.home_private enable row level security;
alter table public.memberships enable row level security;
alter table public.ownership_periods enable row level security;
alter table public.invitations enable row level security;
alter table public.transfers enable row level security;
alter table public.home_stories enable row level security;
alter table public.notifications enable row level security;
alter table public.push_tokens enable row level security;

/* -------------------------------------------------------------------------
 * People: your own row only
 * ---------------------------------------------------------------------- */

grant select on public.people to authenticated;
-- Email follows the verified login and is set by the database, never the app.
grant update (display_name, phone, time_zone, quiet_hours_start, quiet_hours_end)
  on public.people to authenticated;

create policy "people: read your own row" on public.people
  for select to authenticated
  using (auth_user_id = (select auth.uid()));

create policy "people: update your own row" on public.people
  for update to authenticated
  using (auth_user_id = (select auth.uid()))
  with check (auth_user_id = (select auth.uid()));

grant select on public.person_roles to authenticated;

create policy "person_roles: read your own" on public.person_roles
  for select to authenticated
  using (person_id = (select app.current_person_id()));

/* -------------------------------------------------------------------------
 * The rulebook: readable by any signed-in person, changed only by migration
 * ---------------------------------------------------------------------- */

grant select on public.roles, public.permissions, public.role_permissions to authenticated;

create policy "roles: readable" on public.roles for select to authenticated using (true);
create policy "permissions: readable" on public.permissions for select to authenticated using (true);
create policy "role_permissions: readable" on public.role_permissions for select to authenticated using (true);

/* -------------------------------------------------------------------------
 * Homes
 * ---------------------------------------------------------------------- */

grant select on public.homes to authenticated;
-- Creating and deleting a home, its public id and its tenure belong to server
-- functions (step 5), never to a direct write.
grant update (property_type, address_line1, city, state, postal_code, year_built, square_feet, climate)
  on public.homes to authenticated;

create policy "homes: members with view_record" on public.homes
  for select to authenticated
  using (app.can(id, 'view_record'));

create policy "homes: edit with edit_property" on public.homes
  for update to authenticated
  using (app.can(id, 'edit_property'))
  with check (app.can(id, 'edit_property'));

grant select on public.home_private to authenticated;
grant insert (home_id, tenure, nickname, photo_path, mailing_address) on public.home_private to authenticated;
grant update (nickname, photo_path, mailing_address) on public.home_private to authenticated;

create policy "home_private: current tenure, view_record" on public.home_private
  for select to authenticated
  using (app.can(home_id, 'view_record') and tenure = app.current_tenure(home_id));

create policy "home_private: add for the current tenure, edit_property" on public.home_private
  for insert to authenticated
  with check (app.can(home_id, 'edit_property') and tenure = app.current_tenure(home_id));

create policy "home_private: edit the current tenure, edit_property" on public.home_private
  for update to authenticated
  using (app.can(home_id, 'edit_property') and tenure = app.current_tenure(home_id))
  with check (app.can(home_id, 'edit_property') and tenure = app.current_tenure(home_id));

/* -------------------------------------------------------------------------
 * Memberships and ownership: read here, changed only by server functions
 * (last-owner check, transfer rules)
 * ---------------------------------------------------------------------- */

grant select on public.memberships to authenticated;

create policy "memberships: the household, and your own" on public.memberships
  for select to authenticated
  using (person_id = (select app.current_person_id()) or app.can(home_id, 'view_record'));

grant select on public.ownership_periods to authenticated;

create policy "ownership_periods: members with view_record" on public.ownership_periods
  for select to authenticated
  using (app.can(home_id, 'view_record'));

/* -------------------------------------------------------------------------
 * Invitations and transfers: the sender's side, and the recipient's
 * ---------------------------------------------------------------------- */

grant select on public.invitations to authenticated;

create policy "invitations: sender with manage_members, or the invited email" on public.invitations
  for select to authenticated
  using (app.can(home_id, 'manage_members') or email = (select app.current_email()));

grant select on public.transfers to authenticated;

create policy "transfers: sender with transfer_property, or the buyer's email" on public.transfers
  for select to authenticated
  using (app.can(home_id, 'transfer_property') or to_email = (select app.current_email()));

/* -------------------------------------------------------------------------
 * Home stories
 * ---------------------------------------------------------------------- */

alter table public.home_stories alter column written_by_person_id set default app.current_person_id();

grant select on public.home_stories to authenticated;
grant insert (home_id, welcome_note, quirks, local_favorites, breaker_map) on public.home_stories to authenticated;
grant update (welcome_note, quirks, local_favorites, breaker_map, deleted_at) on public.home_stories to authenticated;

create policy "home_stories: members with view_record" on public.home_stories
  for select to authenticated
  using (app.can(home_id, 'view_record'));

create policy "home_stories: write with edit_records, as yourself" on public.home_stories
  for insert to authenticated
  with check (app.can(home_id, 'edit_records') and written_by_person_id = (select app.current_person_id()));

create policy "home_stories: edit with edit_records" on public.home_stories
  for update to authenticated
  using (app.can(home_id, 'edit_records'))
  with check (app.can(home_id, 'edit_records'));

/* -------------------------------------------------------------------------
 * Notifications: server only. Push tokens: your own.
 * ---------------------------------------------------------------------- */

-- notifications: no grants and no policies for signed-in users.

alter table public.push_tokens alter column person_id set default app.current_person_id();

grant select, delete on public.push_tokens to authenticated;
grant insert (token, platform) on public.push_tokens to authenticated;

create policy "push_tokens: read your own" on public.push_tokens
  for select to authenticated
  using (person_id = (select app.current_person_id()));

create policy "push_tokens: add your own" on public.push_tokens
  for insert to authenticated
  with check (person_id = (select app.current_person_id()));

create policy "push_tokens: remove your own" on public.push_tokens
  for delete to authenticated
  using (person_id = (select app.current_person_id()));

-- Sequences behind table defaults are used only through app.next_public_id().
revoke all on sequence app.public_id_seq from public;
