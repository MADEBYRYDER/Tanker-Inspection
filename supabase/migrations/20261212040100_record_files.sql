-- Files: three private Storage buckets.
--
-- Step 3 of docs/SUPABASE-PLAN.md ("Files (Supabase Storage)").
--
--   home-files      `{home_id}/{file}`. Documents, photos and the home photo.
--                   A file is readable exactly when the row that points at it
--                   is: documents.storage_path, media.storage_path or
--                   home_private.photo_path, each under its own table's rules.
--                   A private invoice is hidden here exactly as in the table.
--   uploads         `{person_id}/{file}`. Photos sent for identification
--                   before they join the record. Your own folder only. The
--                   cleanup job (step 10) empties it after 7 days.
--   dispatch-files  Photos contractors add. No access until step 9.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('home-files', 'home-files', false, 52428800,
   array['image/jpeg', 'image/png', 'image/heic', 'image/heif', 'image/webp', 'application/pdf',
         'video/mp4', 'video/quicktime']),
  ('uploads', 'uploads', false, 15728640,
   array['image/jpeg', 'image/png', 'image/heic', 'image/heif', 'image/webp', 'application/pdf']),
  ('dispatch-files', 'dispatch-files', false, 15728640,
   array['image/jpeg', 'image/png', 'image/heic', 'image/heif', 'image/webp'])
on conflict (id) do nothing;

/* ---- home-files ---- */

-- The subqueries run under the reader's own row-level security, so a row the
-- reader cannot see does not exist for this check.
create policy "home-files: read when the record row is readable" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'home-files'
    and (
      exists (select 1 from public.documents d where d.storage_path = storage.objects.name and d.deleted_at is null)
      or exists (select 1 from public.media m where m.storage_path = storage.objects.name and m.deleted_at is null)
      or exists (select 1 from public.home_private p where p.photo_path = storage.objects.name)
    )
  );

-- Upload into a home's folder with add_records (record files) or
-- edit_property (the home photo). Files are never overwritten: a new version
-- is a new path, so there is no update policy.
create policy "home-files: upload with add_records or edit_property" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'home-files'
    and (app.can((storage.foldername(name))[1], 'add_records')
         or app.can((storage.foldername(name))[1], 'edit_property'))
  );

create policy "home-files: remove with edit_records" on storage.objects
  for delete to authenticated
  using (bucket_id = 'home-files' and app.can((storage.foldername(name))[1], 'edit_records'));

/* ---- uploads: your own folder ---- */

create policy "uploads: your own folder" on storage.objects
  for all to authenticated
  using (bucket_id = 'uploads' and (storage.foldername(name))[1] = (select app.current_person_id()))
  with check (bucket_id = 'uploads' and (storage.foldername(name))[1] = (select app.current_person_id()));

/* ---- dispatch-files: no policies until step 9 ---- */
