-- ShipInsure Rep Hub — files as tabs (⚙ Customize tabs → Add a tab → Upload a file)
-- Project: shipinsure-calculators (oiljklutlmtztascnkpm).
-- Run in Supabase → SQL Editor → New query → Run. Safe to re-run (idempotent).
-- Run hub-team-layout.sql first (it adds hub_is_admin() and hub_settings, used below).
--
-- What it adds
--   • A PRIVATE storage bucket "hub-files" (up to 25 MB a file). A file is stored under the
--     uploading rep's own id: <user id>/<random>-<file name>. The tab keeps just that path.
--
-- Security model
--   • Signed-out visitors can't list or open anything.
--   • A rep can open and delete the files they uploaded. Hub admins can open and delete any.
--   • Other signed-in reps can open a file only while a tab in the published team layout uses it.
-- ────────────────────────────────────────────────────────────────────────────

begin;

insert into storage.buckets (id, name, public, file_size_limit)
values ('hub-files', 'hub-files', false, 26214400)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists hub_files_read   on storage.objects;
drop policy if exists hub_files_insert on storage.objects;
drop policy if exists hub_files_delete on storage.objects;

create policy hub_files_read on storage.objects for select to authenticated using (
  bucket_id = 'hub-files' and (
    (storage.foldername(objects.name))[1] = auth.uid()::text
    or public.hub_is_admin()
    or exists (select 1 from public.hub_settings s
       where s.key = 'tab_layout'
         and s.value -> 'custom' @> jsonb_build_array(jsonb_build_object('file', jsonb_build_object('path', objects.name))))));
create policy hub_files_insert on storage.objects for insert to authenticated with check (
  bucket_id = 'hub-files' and (storage.foldername(objects.name))[1] = auth.uid()::text);
create policy hub_files_delete on storage.objects for delete to authenticated using (
  bucket_id = 'hub-files' and ((storage.foldername(objects.name))[1] = auth.uid()::text or public.hub_is_admin()));

commit;
