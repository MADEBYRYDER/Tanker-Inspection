-- Dwella's home-record tables, and who may read and change them.
--
-- Step 3 of docs/SUPABASE-PLAN.md ("Dwella tables" and "Permissions").
--
-- The database version of redactForTransfer (src/core/engine/transfer.ts):
--   * Every row is stamped with the home's tenure when it is written. A sale
--     adds one to the home's tenure.
--   * Work marked `transferable` stays readable by whoever holds the home.
--     Rows marked `private` are readable only during the tenure that wrote them.
--   * What the next owner never inherits lives in side tables that are readable
--     only during the tenure that wrote them, whatever the visibility:
--       event_costs, completion_costs  (money, also needs view_costs)
--       component_notes, completion_notes  (personal notes)
--   * Service requests are the household's own and never transfer.
--
-- Providers, dispatch, subscriptions, care visits, AI usage, the waitlist and
-- share links get their tables in the steps that use them (7, 8, 9, 11).

/* -------------------------------------------------------------------------
 * The tenure stamp
 * ---------------------------------------------------------------------- */

-- Stamps a new row with its home's current tenure, whatever the app sent.
create function app.stamp_tenure() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select tenure into new.tenure from public.homes where id = new.home_id;
  if new.tenure is null then
    raise exception 'home % does not exist', new.home_id using errcode = 'foreign_key_violation';
  end if;
  return new;
end
$$;

-- A row never moves to another home or another tenure.
create function app.keep_home_and_tenure() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.home_id is distinct from old.home_id or new.tenure is distinct from old.tenure then
    raise exception 'a record row cannot change its home or tenure' using errcode = 'check_violation';
  end if;
  return new;
end
$$;

/* -------------------------------------------------------------------------
 * Tables
 * ---------------------------------------------------------------------- */

create table public.components (
  id text primary key,
  home_id text not null references public.homes (id) on delete cascade,
  tenure integer not null,
  category text not null check (category in ('hvac', 'water_heater', 'roof', 'electrical', 'plumbing',
    'appliance', 'windows', 'exterior', 'flooring', 'safety', 'structure', 'other')),
  type text not null check (char_length(type) <= 200),
  name text not null check (char_length(name) <= 200),
  location text check (char_length(location) <= 200),
  manufacturer text check (char_length(manufacturer) <= 200),
  model_number text check (char_length(model_number) <= 200),
  serial_number text check (char_length(serial_number) <= 200),
  installed_on date,
  manufactured_year integer check (manufactured_year between 1800 and 2200),
  age_provenance text not null default 'unknown'
    check (age_provenance in ('documented', 'contractor', 'estimated', 'unknown')),
  -- [{key, label, value, provenance}] and [{provider, kind, …, provenance, documentId}]
  specs jsonb not null default '[]' check (jsonb_typeof(specs) = 'array'),
  warranties jsonb not null default '[]' check (jsonb_typeof(warranties) = 'array'),
  document_ids text[] not null default '{}',
  identification_confidence numeric not null default 1 check (identification_confidence between 0 and 1),
  identification_source text not null default 'manual'
    check (identification_source in ('ai_scan', 'manual', 'contractor')),
  open_questions jsonb not null default '[]' check (jsonb_typeof(open_questions) = 'array'),
  retired_on date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (id, home_id)
);
create index components_home on public.components (home_id, updated_at);
comment on table public.components is 'HomeComponent. Always transfers; its notes live in component_notes.';

-- A component's notes, kept per tenure so the next owner does not inherit them.
create table public.component_notes (
  component_id text not null,
  home_id text not null,
  tenure integer not null,
  notes text not null check (char_length(notes) <= 10000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (component_id, tenure),
  foreign key (component_id, home_id) references public.components (id, home_id) on delete cascade
);

create table public.documents (
  id text primary key,
  home_id text not null references public.homes (id) on delete cascade,
  tenure integer not null,
  title text not null check (char_length(title) <= 300),
  kind text not null check (kind in ('invoice', 'receipt', 'warranty', 'manual', 'permit', 'inspection', 'other')),
  -- The file in the home-files bucket: `{home_id}/{file}`. Null for a document with no file.
  storage_path text unique check (starts_with(storage_path, home_id || '/')),
  added_at timestamptz not null default now(),
  visibility text not null default 'private' check (visibility in ('transferable', 'private')),
  extracted jsonb check (extracted is null or jsonb_typeof(extracted) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index documents_home on public.documents (home_id, updated_at);

create table public.media (
  id text primary key,
  home_id text not null references public.homes (id) on delete cascade,
  tenure integer not null,
  component_id text,
  storage_path text unique check (starts_with(storage_path, home_id || '/')),
  kind text not null default 'photo' check (kind in ('photo', 'video')),
  role text not null default 'detail' check (role in ('nameplate', 'overview', 'detail', 'issue', 'completion')),
  captured_at timestamptz not null default now(),
  caption text check (char_length(caption) <= 1000),
  -- The app has no visibility on a photo. Sync marks a photo private when
  -- everything it belongs to is private (a private entry, a service request).
  visibility text not null default 'transferable' check (visibility in ('transferable', 'private')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  foreign key (component_id, home_id) references public.components (id, home_id) on delete set null (component_id)
);
create index media_home on public.media (home_id, updated_at);

create table public.timeline_events (
  id text primary key,
  home_id text not null references public.homes (id) on delete cascade,
  tenure integer not null,
  component_id text,
  date date not null,
  type text not null check (type in ('installation', 'service', 'repair', 'replacement', 'inspection',
    'improvement', 'issue')),
  title text not null check (char_length(title) <= 300),
  description text check (char_length(description) <= 10000),
  vendor text check (char_length(vendor) <= 200),
  document_ids text[] not null default '{}',
  photo_ids text[] not null default '{}',
  source text not null default 'owner' check (source in ('owner', 'ai_document', 'contractor', 'system')),
  visibility text not null default 'transferable' check (visibility in ('transferable', 'private')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (id, home_id),
  foreign key (component_id, home_id) references public.components (id, home_id) on delete set null (component_id)
);
create index timeline_events_home on public.timeline_events (home_id, updated_at);
comment on table public.timeline_events is 'TimelineEvent without its cost. The cost is in event_costs.';

-- What the owner paid. One row per event and tenure.
create table public.event_costs (
  event_id text not null,
  home_id text not null,
  tenure integer not null,
  cost_cents bigint check (cost_cents >= 0),
  -- The Dwella charge the entry came from, when Dwella did and billed the work.
  source_charge_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (event_id, tenure),
  foreign key (event_id, home_id) references public.timeline_events (id, home_id) on delete cascade
);
create unique index event_costs_source_charge on public.event_costs (source_charge_id) where source_charge_id is not null;

create table public.maintenance_completions (
  id text primary key,
  home_id text not null references public.homes (id) on delete cascade,
  tenure integer not null,
  template_id text not null check (char_length(template_id) <= 200),
  component_id text,
  completed_on date not null,
  performed_by text not null check (performed_by in ('diy', 'pro')),
  vendor text check (char_length(vendor) <= 200),
  timeline_event_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (id, home_id),
  foreign key (component_id, home_id) references public.components (id, home_id) on delete set null (component_id),
  foreign key (timeline_event_id, home_id) references public.timeline_events (id, home_id) on delete set null (timeline_event_id)
);
create index maintenance_completions_home on public.maintenance_completions (home_id, updated_at);

create table public.completion_costs (
  completion_id text not null,
  home_id text not null,
  tenure integer not null,
  cost_cents bigint check (cost_cents >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (completion_id, tenure),
  foreign key (completion_id, home_id) references public.maintenance_completions (id, home_id) on delete cascade
);

create table public.completion_notes (
  completion_id text not null,
  home_id text not null,
  tenure integer not null,
  notes text not null check (char_length(notes) <= 10000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (completion_id, tenure),
  foreign key (completion_id, home_id) references public.maintenance_completions (id, home_id) on delete cascade
);

-- The household's copy of a request for service. Written by
-- submit_service_request (step 9); never transfers.
create table public.service_requests (
  id text primary key,
  home_id text not null references public.homes (id) on delete cascade,
  tenure integer not null,
  component_id text,
  task_key text,
  title text not null check (char_length(title) <= 300),
  problem_description text not null check (char_length(problem_description) <= 10000),
  urgency text not null check (urgency in ('emergency', 'soon', 'routine')),
  status text not null default 'draft' check (status in ('draft', 'submitted', 'scheduled', 'completed', 'cancelled')),
  provider_id text,
  photo_ids text[] not null default '{}',
  packet jsonb not null default '{}' check (jsonb_typeof(packet) = 'object'),
  submitted_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  foreign key (component_id, home_id) references public.components (id, home_id) on delete set null (component_id)
);
create index service_requests_home on public.service_requests (home_id, updated_at);

/* -------------------------------------------------------------------------
 * Triggers: tenure stamp, fixed home and tenure, updated_at
 * ---------------------------------------------------------------------- */

do $$
declare t text;
begin
  foreach t in array array['components', 'component_notes', 'documents', 'media', 'timeline_events', 'event_costs',
                           'maintenance_completions', 'completion_costs', 'completion_notes', 'service_requests']
  loop
    execute format('create trigger %1$s_stamp_tenure before insert on public.%1$I
                      for each row execute function app.stamp_tenure()', t);
    execute format('create trigger %1$s_keep_home before update on public.%1$I
                      for each row execute function app.keep_home_and_tenure()', t);
    execute format('create trigger %1$s_touch before update on public.%1$I
                      for each row execute function app.touch_updated_at()', t);
  end loop;
end
$$;

/* -------------------------------------------------------------------------
 * Grants and row-level security
 *
 * Signed-in people never send home_id changes, tenure, timestamps or
 * deleted rows back to life: those columns are not granted for update.
 * Deleting is setting deleted_at, with edit_records.
 * ---------------------------------------------------------------------- */

revoke all on public.components, public.component_notes, public.documents, public.media,
  public.timeline_events, public.event_costs, public.maintenance_completions,
  public.completion_costs, public.completion_notes, public.service_requests
  from anon, authenticated;

grant all on public.components, public.component_notes, public.documents, public.media,
  public.timeline_events, public.event_costs, public.maintenance_completions,
  public.completion_costs, public.completion_notes, public.service_requests
  to service_role;

alter table public.components enable row level security;
alter table public.component_notes enable row level security;
alter table public.documents enable row level security;
alter table public.media enable row level security;
alter table public.timeline_events enable row level security;
alter table public.event_costs enable row level security;
alter table public.maintenance_completions enable row level security;
alter table public.completion_costs enable row level security;
alter table public.completion_notes enable row level security;
alter table public.service_requests enable row level security;

-- Components: always transfer.
grant select on public.components to authenticated;
grant insert (id, home_id, category, type, name, location, manufacturer, model_number, serial_number,
  installed_on, manufactured_year, age_provenance, specs, warranties, document_ids,
  identification_confidence, identification_source, open_questions, retired_on, created_at)
  on public.components to authenticated;
grant update (category, type, name, location, manufacturer, model_number, serial_number,
  installed_on, manufactured_year, age_provenance, specs, warranties, document_ids,
  identification_confidence, identification_source, open_questions, retired_on, deleted_at)
  on public.components to authenticated;

create policy "components: view_record" on public.components
  for select to authenticated using (app.can(home_id, 'view_record'));
create policy "components: add with add_records" on public.components
  for insert to authenticated with check (app.can(home_id, 'add_records'));
create policy "components: edit with edit_records" on public.components
  for update to authenticated
  using (app.can(home_id, 'edit_records')) with check (app.can(home_id, 'edit_records'));

-- Documents, photos and timeline entries: transferable, or this tenure's own.
grant select on public.documents to authenticated;
grant insert (id, home_id, title, kind, storage_path, added_at, visibility, extracted, created_at)
  on public.documents to authenticated;
grant update (title, kind, storage_path, visibility, extracted, deleted_at) on public.documents to authenticated;

create policy "documents: view_record, transferable or this tenure" on public.documents
  for select to authenticated
  using (app.can(home_id, 'view_record') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)));
create policy "documents: add with add_records" on public.documents
  for insert to authenticated with check (app.can(home_id, 'add_records'));
create policy "documents: edit with edit_records" on public.documents
  for update to authenticated
  using (app.can(home_id, 'edit_records') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)))
  with check (app.can(home_id, 'edit_records') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)));

grant select on public.media to authenticated;
grant insert (id, home_id, component_id, storage_path, kind, role, captured_at, caption, visibility, created_at)
  on public.media to authenticated;
grant update (component_id, storage_path, kind, role, caption, visibility, deleted_at) on public.media to authenticated;

create policy "media: view_record, transferable or this tenure" on public.media
  for select to authenticated
  using (app.can(home_id, 'view_record') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)));
create policy "media: add with add_records" on public.media
  for insert to authenticated with check (app.can(home_id, 'add_records'));
create policy "media: edit with edit_records" on public.media
  for update to authenticated
  using (app.can(home_id, 'edit_records') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)))
  with check (app.can(home_id, 'edit_records') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)));

grant select on public.timeline_events to authenticated;
grant insert (id, home_id, component_id, date, type, title, description, vendor, document_ids, photo_ids,
  source, visibility, created_at) on public.timeline_events to authenticated;
grant update (component_id, date, type, title, description, vendor, document_ids, photo_ids, source,
  visibility, deleted_at) on public.timeline_events to authenticated;

create policy "timeline_events: view_record, transferable or this tenure" on public.timeline_events
  for select to authenticated
  using (app.can(home_id, 'view_record') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)));
create policy "timeline_events: add with add_records" on public.timeline_events
  for insert to authenticated with check (app.can(home_id, 'add_records'));
create policy "timeline_events: edit with edit_records" on public.timeline_events
  for update to authenticated
  using (app.can(home_id, 'edit_records') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)))
  with check (app.can(home_id, 'edit_records') and (visibility = 'transferable' or tenure = app.current_tenure(home_id)));

-- Completions: the work transfers (the schedule depends on it); cost and notes do not.
grant select on public.maintenance_completions to authenticated;
grant insert (id, home_id, template_id, component_id, completed_on, performed_by, vendor, timeline_event_id, created_at)
  on public.maintenance_completions to authenticated;
grant update (component_id, completed_on, performed_by, vendor, timeline_event_id, deleted_at)
  on public.maintenance_completions to authenticated;

create policy "maintenance_completions: view_record" on public.maintenance_completions
  for select to authenticated using (app.can(home_id, 'view_record'));
create policy "maintenance_completions: add with complete_tasks" on public.maintenance_completions
  for insert to authenticated with check (app.can(home_id, 'complete_tasks'));
create policy "maintenance_completions: edit with complete_tasks" on public.maintenance_completions
  for update to authenticated
  using (app.can(home_id, 'complete_tasks')) with check (app.can(home_id, 'complete_tasks'));

-- Money: view_costs, this tenure only.
grant select, delete on public.event_costs, public.completion_costs to authenticated;
grant insert (event_id, home_id, cost_cents, source_charge_id) on public.event_costs to authenticated;
grant update (cost_cents, source_charge_id) on public.event_costs to authenticated;
grant insert (completion_id, home_id, cost_cents) on public.completion_costs to authenticated;
grant update (cost_cents) on public.completion_costs to authenticated;

create policy "event_costs: view_costs, this tenure" on public.event_costs
  for all to authenticated
  using (app.can(home_id, 'view_costs') and tenure = app.current_tenure(home_id))
  with check (app.can(home_id, 'view_costs') and tenure = app.current_tenure(home_id));
create policy "completion_costs: view_costs, this tenure" on public.completion_costs
  for all to authenticated
  using (app.can(home_id, 'view_costs') and tenure = app.current_tenure(home_id))
  with check (app.can(home_id, 'view_costs') and tenure = app.current_tenure(home_id));

-- Notes: the household's own, this tenure only.
grant select, delete on public.component_notes, public.completion_notes to authenticated;
grant insert (component_id, home_id, notes) on public.component_notes to authenticated;
grant update (notes) on public.component_notes to authenticated;
grant insert (completion_id, home_id, notes) on public.completion_notes to authenticated;
grant update (notes) on public.completion_notes to authenticated;

create policy "component_notes: read, this tenure" on public.component_notes
  for select to authenticated
  using (app.can(home_id, 'view_record') and tenure = app.current_tenure(home_id));
create policy "component_notes: add with add_records, this tenure" on public.component_notes
  for insert to authenticated
  with check (app.can(home_id, 'add_records') and tenure = app.current_tenure(home_id));
create policy "component_notes: edit with edit_records, this tenure" on public.component_notes
  for update to authenticated
  using (app.can(home_id, 'edit_records') and tenure = app.current_tenure(home_id))
  with check (app.can(home_id, 'edit_records') and tenure = app.current_tenure(home_id));
create policy "component_notes: remove with edit_records, this tenure" on public.component_notes
  for delete to authenticated
  using (app.can(home_id, 'edit_records') and tenure = app.current_tenure(home_id));

create policy "completion_notes: read, this tenure" on public.completion_notes
  for select to authenticated
  using (app.can(home_id, 'view_record') and tenure = app.current_tenure(home_id));
create policy "completion_notes: write with complete_tasks, this tenure" on public.completion_notes
  for all to authenticated
  using (app.can(home_id, 'complete_tasks') and tenure = app.current_tenure(home_id))
  with check (app.can(home_id, 'complete_tasks') and tenure = app.current_tenure(home_id));

-- Service requests: read here, written by submit_service_request (step 9).
grant select on public.service_requests to authenticated;

create policy "service_requests: view_record, this tenure" on public.service_requests
  for select to authenticated
  using (app.can(home_id, 'view_record') and tenure = app.current_tenure(home_id));

revoke all on function app.stamp_tenure(), app.keep_home_and_tenure() from public;
