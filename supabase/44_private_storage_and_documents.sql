-- ============================================================
--  Blue Crane Vistas Portal — private file storage + feedback documents
--
--  1) The "photos" storage folder becomes PRIVATE. Plain web links stop
--     working; the app asks for temporary links (valid a few hours) instead.
--     A file can only be opened by someone who may see the record it belongs
--     to — the same rules as the app already uses:
--       unit photos        -> who can see that unit photo
--       pet photos         -> who can see that pet
--       layout drawings    -> who can see that layout
--       communal photos    -> who can see that communal entity photo
--       conduct rules PDF  -> every signed-in user (as now)
--       ticket photos      -> who can see that ticket
--       feedback files     -> who can see that ticket
--     Nothing is moved; existing files simply become private.
--
--  2) Feedback attachments can now also be documents (PDF, Word, Excel).
--     The file name, type and size are stored with the attachment.
--
--  Run AFTER 43_ticket_entity_type.sql.  Safe to re-run.
--  (The Ask the Rules assistant reads the PDF with admin rights, so it is
--   not affected.)
-- ============================================================

-- 1) Private bucket. Files up to 25 MB (the app limits feedback documents to 10 MB).
update storage.buckets set public = false, file_size_limit = 26214400 where id = 'photos';

-- Readable only if the matching record is visible to the signed-in user.
-- (These look-ups run with the user's own access rules.)
drop policy if exists "bcv photos public read" on storage.objects;
drop policy if exists "bcv photos read if allowed" on storage.objects;
create policy "bcv photos read if allowed"
  on storage.objects for select
  using (
    bucket_id = 'photos' and auth.role() = 'authenticated' and (
         exists (select 1 from unit_photos          x where x.storage_path = storage.objects.name)
      or exists (select 1 from pets                 x where x.photo_path   = storage.objects.name)
      or exists (select 1 from unit_layouts         x where x.drawing_path = storage.objects.name)
      or exists (select 1 from communal_area_photos x where x.storage_path = storage.objects.name)
      or exists (select 1 from documents            x where x.storage_path = storage.objects.name)
      or exists (select 1 from ticket_photos        x where x.storage_path = storage.objects.name)
      or exists (select 1 from feedback_photos      x where x.storage_path = storage.objects.name)
    )
  );

-- Look-ups by file path stay quick.
create index if not exists idx_unit_photos_path     on unit_photos(storage_path);
create index if not exists idx_area_photos_path     on communal_area_photos(storage_path);
create index if not exists idx_ticket_photos_path   on ticket_photos(storage_path);
create index if not exists idx_feedback_photos_path on feedback_photos(storage_path);

-- 2) Feedback attachments: photos or documents.
alter table feedback_photos add column if not exists file_name  text;
alter table feedback_photos add column if not exists mime_type  text;
alter table feedback_photos add column if not exists size_bytes bigint;
