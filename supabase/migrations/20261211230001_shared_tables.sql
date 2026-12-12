-- Shared tables for Keyward and Dwella.
--
-- Step 2 of docs/SUPABASE-PLAN.md ("Database design" → "Shared tables").
-- Row-level security and grants are in the next migrations; nothing here is
-- reachable from the apps until those run.
--
-- Ids are text so the ids Dwella already made on phones (`cmp_…`, `own_…`)
-- upload unchanged. Every table that syncs carries `updated_at`, set by the
-- database, so a phone can ask for "what changed since".

create schema if not exists app;
comment on schema app is 'Helpers for permissions, triggers and ids. Not exposed through the API.';
revoke all on schema app from public;

/* -------------------------------------------------------------------------
 * Helpers
 * ---------------------------------------------------------------------- */

-- A prefixed random id, the same shape the app makes: `per_3f2a…`.
create function app.new_id(prefix text) returns text
language sql volatile set search_path = '' as $$
  select prefix || '_' || replace(gen_random_uuid()::text, '-', '')
$$;

create function app.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end
$$;

-- Public ids (`DW-100000`): the building's quotable number, like a VIN.
create sequence app.public_id_seq start with 100000 minvalue 100000;

-- Skips numbers already taken, because homes uploaded from a phone keep the
-- random public id the phone gave them.
create function app.next_public_id() returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  candidate text;
begin
  loop
    candidate := 'DW-' || lpad(nextval('app.public_id_seq')::text, 6, '0');
    exit when not exists (select 1 from public.homes where public_id = candidate);
  end loop;
  return candidate;
end
$$;

-- A cleaned-up address for "one building, one record" (decision D4).
--
-- Deliberately simple until a real address service is chosen: lower case,
-- punctuation removed, common street words shortened, plus the 5-digit ZIP.
-- "412 Marsh Point Lane, 29464" and "412 marsh point ln., 29464" match.
-- Null unless there is both a street line and a postal code.
create function app.address_key(line1 text, postal_code text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  street text;
  zip text;
begin
  street := lower(coalesce(line1, ''));
  street := regexp_replace(street, '[^a-z0-9]+', ' ', 'g');
  street := regexp_replace(street, '\mstreet\M', 'st', 'g');
  street := regexp_replace(street, '\mavenue\M', 'ave', 'g');
  street := regexp_replace(street, '\mroad\M', 'rd', 'g');
  street := regexp_replace(street, '\mdrive\M', 'dr', 'g');
  street := regexp_replace(street, '\mlane\M', 'ln', 'g');
  street := regexp_replace(street, '\mboulevard\M', 'blvd', 'g');
  street := regexp_replace(street, '\mcourt\M', 'ct', 'g');
  street := regexp_replace(street, '\mplace\M', 'pl', 'g');
  street := regexp_replace(street, '\mcircle\M', 'cir', 'g');
  street := regexp_replace(street, '\mhighway\M', 'hwy', 'g');
  street := regexp_replace(street, '\mparkway\M', 'pkwy', 'g');
  street := regexp_replace(street, '\mterrace\M', 'ter', 'g');
  street := regexp_replace(street, '\mapartment\M', 'apt', 'g');
  street := regexp_replace(street, '\msuite\M', 'ste', 'g');
  street := regexp_replace(street, '\mnorth\M', 'n', 'g');
  street := regexp_replace(street, '\msouth\M', 's', 'g');
  street := regexp_replace(street, '\meast\M', 'e', 'g');
  street := regexp_replace(street, '\mwest\M', 'w', 'g');
  street := btrim(regexp_replace(street, '\s+', ' ', 'g'));
  zip := left(regexp_replace(coalesce(postal_code, ''), '[^0-9]', '', 'g'), 5);
  if street = '' or length(zip) < 5 then
    return null;
  end if;
  return street || '|' || zip;
end
$$;

/* -------------------------------------------------------------------------
 * People
 * ---------------------------------------------------------------------- */

-- One row per human, with or without a login. `auth.users` is the login;
-- this is the person. A Keyward agent can add a client before they ever sign
-- in; the first verified sign-in with that email links the two.
create table public.people (
  id text primary key default app.new_id('per'),
  auth_user_id uuid unique references auth.users (id) on delete set null,
  display_name text not null default '' check (char_length(display_name) <= 120),
  -- A copy of the verified email from the login, lower case. What links a
  -- person to invitations and to rows Keyward made before they signed in.
  email text check (email = lower(email) and char_length(email) <= 320),
  -- Contact only (callbacks, optional texts). Never used to sign in or match.
  phone text check (char_length(phone) <= 40),
  time_zone text check (char_length(time_zone) <= 64),
  quiet_hours_start time,
  quiet_hours_end time,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
-- One human per email address.
create unique index people_email_key on public.people (email) where deleted_at is null;

-- What a person is overall. What they may do on one home is a membership.
create table public.person_roles (
  person_id text not null references public.people (id) on delete cascade,
  role text not null check (role in ('client', 'agent', 'brokerage_admin', 'homeowner', 'contractor', 'operator')),
  granted_at timestamptz not null default now(),
  granted_by text references public.people (id) on delete set null,
  primary key (person_id, role)
);

/* -------------------------------------------------------------------------
 * The permission rulebook
 *
 * Filled by the generated migration from ROLE_PERMISSIONS in
 * src/core/account.ts (npm run db:role-permissions). A unit test fails if the
 * two ever differ.
 * ---------------------------------------------------------------------- */

create table public.roles (
  role text primary key
);

create table public.permissions (
  permission text primary key
);

create table public.role_permissions (
  role text not null references public.roles (role) on delete cascade,
  permission text not null references public.permissions (permission) on delete cascade,
  primary key (role, permission)
);

/* -------------------------------------------------------------------------
 * Homes
 * ---------------------------------------------------------------------- */

-- The facts about the building. They stay with it through every sale.
create table public.homes (
  id text primary key default app.new_id('home'),
  public_id text not null unique default app.next_public_id() check (public_id ~ '^DW-[0-9]{6,}$'),
  property_type text not null default 'primary'
    check (property_type in ('primary', 'secondary', 'rental', 'condo', 'renovation')),
  address_line1 text check (char_length(address_line1) <= 200),
  city text check (char_length(city) <= 120),
  state text check (char_length(state) <= 60),
  postal_code text check (char_length(postal_code) <= 20),
  address_key text generated always as (app.address_key(address_line1, postal_code)) stored,
  year_built integer check (year_built between 1600 and 2100),
  square_feet integer check (square_feet between 1 and 999999),
  climate text not null default 'temperate'
    check (climate in ('humid_subtropical', 'temperate', 'cold', 'arid', 'coastal')),
  -- Goes up by one at every sale. Private rows stamped with an older tenure
  -- become unreadable, which is how the seller's money and notes stay behind.
  tenure integer not null default 1 check (tenure >= 1),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
-- One building, one record.
create unique index homes_address_key on public.homes (address_key)
  where address_key is not null and deleted_at is null;

-- This household's own details about the home. A new tenure starts with none,
-- so a sale leaves the seller's nickname, photo and mailing address behind.
create table public.home_private (
  home_id text not null references public.homes (id) on delete cascade,
  tenure integer not null check (tenure >= 1),
  nickname text check (char_length(nickname) <= 120),
  photo_path text check (char_length(photo_path) <= 500),
  mailing_address jsonb check (jsonb_typeof(mailing_address) = 'object'),
  default_payment_method_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (home_id, tenure)
);

/* -------------------------------------------------------------------------
 * Who may reach which home
 * ---------------------------------------------------------------------- */

create table public.memberships (
  id text primary key default app.new_id('mem'),
  home_id text not null references public.homes (id) on delete cascade,
  person_id text not null references public.people (id) on delete cascade,
  role text not null references public.roles (role),
  relationship text check (relationship in ('owner', 'renter', 'manager', 'household')),
  display_name text not null default '' check (char_length(display_name) <= 120),
  billing_admin boolean not null default false,
  expires_at timestamptz,
  pending boolean not null default false,
  added_by text references public.people (id) on delete set null,
  added_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (home_id, person_id),
  -- A professional's access always ends.
  check (role <> 'professional' or expires_at is not null)
);
create index memberships_person_idx on public.memberships (person_id);

-- Who held the home, and when. Rows are only ever added; see the trigger below.
create table public.ownership_periods (
  id text primary key default app.new_id('own'),
  home_id text not null references public.homes (id) on delete cascade,
  person_id text references public.people (id) on delete set null,
  owner_label text not null check (char_length(owner_label) <= 120),
  started_on date not null,
  ended_on date check (ended_on >= started_on),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index ownership_periods_home_idx on public.ownership_periods (home_id);
create unique index ownership_periods_one_open on public.ownership_periods (home_id) where ended_on is null;

-- Append-only: a period may be closed once and lose its person when that
-- person is deleted. Nothing else about it ever changes, and it is removed only
-- along with its home.
create function app.guard_ownership_period() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    if exists (select 1 from public.homes where id = old.home_id) then
      raise exception 'Ownership periods are append-only and cannot be deleted.'
        using errcode = 'check_violation';
    end if;
    return old;
  end if;

  if new.id is distinct from old.id
     or new.home_id is distinct from old.home_id
     or new.owner_label is distinct from old.owner_label
     or new.started_on is distinct from old.started_on
     or new.created_at is distinct from old.created_at
     or (new.person_id is distinct from old.person_id and new.person_id is not null)
     or (new.ended_on is distinct from old.ended_on and old.ended_on is not null) then
    raise exception 'Ownership periods are append-only: only an open period can be closed.'
      using errcode = 'check_violation';
  end if;
  return new;
end
$$;

create trigger ownership_periods_append_only
  before update or delete on public.ownership_periods
  for each row execute function app.guard_ownership_period();

create table public.invitations (
  id text primary key default app.new_id('inv'),
  home_id text not null references public.homes (id) on delete cascade,
  email text not null check (email = lower(email) and char_length(email) <= 320),
  display_name text not null check (char_length(display_name) <= 120),
  -- Owner is never granted by invitation; it is transferred.
  role text not null references public.roles (role) check (role <> 'owner'),
  invited_by text references public.people (id) on delete set null,
  -- SHA-256 of the link token. The token itself only ever leaves in the email.
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  accepted_at timestamptz,
  accepted_by text references public.people (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index invitations_home_idx on public.invitations (home_id);
create index invitations_email_idx on public.invitations (email) where accepted_at is null;

create table public.transfers (
  id text primary key default app.new_id('xfer'),
  home_id text not null references public.homes (id) on delete cascade,
  -- Empty for an agent-led closing, where the seller never used Dwella.
  from_person_id text references public.people (id) on delete set null,
  to_email text not null check (to_email = lower(to_email) and char_length(to_email) <= 320),
  effective_on date not null,
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  accepted_at timestamptz,
  accepted_by text references public.people (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index transfers_home_idx on public.transfers (home_id);
create index transfers_email_idx on public.transfers (to_email) where accepted_at is null;

/* -------------------------------------------------------------------------
 * The seller's story, for the closing-day handoff
 * ---------------------------------------------------------------------- */

create table public.home_stories (
  id text primary key default app.new_id('story'),
  home_id text not null references public.homes (id) on delete cascade,
  written_by_person_id text references public.people (id) on delete set null,
  welcome_note text check (char_length(welcome_note) <= 10000),
  quirks text check (char_length(quirks) <= 10000),
  local_favorites text check (char_length(local_favorites) <= 10000),
  breaker_map jsonb,
  -- Written to be handed on. Always transfers.
  visibility text not null default 'transferable' check (visibility = 'transferable'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index home_stories_home_idx on public.home_stories (home_id);

/* -------------------------------------------------------------------------
 * Messages waiting to be sent, and where to push them
 * ---------------------------------------------------------------------- */

create table public.notifications (
  id text primary key default app.new_id('ntf'),
  person_id text not null references public.people (id) on delete cascade,
  channel text not null check (channel in ('email', 'sms', 'push')),
  template text not null check (char_length(template) <= 120),
  data jsonb not null default '{}'::jsonb,
  send_after timestamptz not null default now(),
  sent_at timestamptz,
  error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index notifications_due_idx on public.notifications (send_after) where sent_at is null;

create table public.push_tokens (
  person_id text not null references public.people (id) on delete cascade,
  token text not null check (char_length(token) <= 400),
  platform text not null check (platform in ('ios', 'android', 'web')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (person_id, token)
);

/* -------------------------------------------------------------------------
 * updated_at on every change
 * ---------------------------------------------------------------------- */

create trigger people_touch before update on public.people
  for each row execute function app.touch_updated_at();
create trigger homes_touch before update on public.homes
  for each row execute function app.touch_updated_at();
create trigger home_private_touch before update on public.home_private
  for each row execute function app.touch_updated_at();
create trigger memberships_touch before update on public.memberships
  for each row execute function app.touch_updated_at();
create trigger ownership_periods_touch before update on public.ownership_periods
  for each row execute function app.touch_updated_at();
create trigger invitations_touch before update on public.invitations
  for each row execute function app.touch_updated_at();
create trigger transfers_touch before update on public.transfers
  for each row execute function app.touch_updated_at();
create trigger home_stories_touch before update on public.home_stories
  for each row execute function app.touch_updated_at();
create trigger notifications_touch before update on public.notifications
  for each row execute function app.touch_updated_at();
create trigger push_tokens_touch before update on public.push_tokens
  for each row execute function app.touch_updated_at();
