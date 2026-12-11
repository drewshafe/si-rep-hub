-- ShipInsure Rep Hub — fix: uploads into Merchant Folders ("new row violates row-level security policy")
-- Project: shipinsure-calculators (oiljklutlmtztascnkpm). Run in Supabase → SQL Editor → New query → Run.
-- Safe to re-run.
--
-- What was wrong
--   per-rep-folders.sql (section 6) checks that an uploaded file's path starts with a folder the rep
--   owns. Inside that check, the bare word `name` resolved to the merchant's folder name
--   (merchants.name, e.g. "Allbirds") instead of the file's path (storage.objects.name), so the folder
--   id never matched: every upload was refused, and opening or deleting uploaded files failed the same way.
--
-- What this does
--   Recreates the three merchant-docs rules with the file path named explicitly (objects.name).
--   Who can do what is unchanged: the folder's owner, or a hub admin, can upload, open and delete;
--   the rep who uploaded a file can always delete it.
-- ────────────────────────────────────────────────────────────────────────────

begin;

drop policy if exists merchant_docs_own_read   on storage.objects;
drop policy if exists merchant_docs_own_insert on storage.objects;
drop policy if exists merchant_docs_own_delete on storage.objects;

create policy merchant_docs_own_read on storage.objects for select to authenticated using (
  bucket_id = 'merchant-docs' and exists (select 1 from public.merchants m
    where m.id::text = (storage.foldername(objects.name))[1] and (m.rep_id = auth.uid() or public.hub_is_admin())));
create policy merchant_docs_own_insert on storage.objects for insert to authenticated with check (
  bucket_id = 'merchant-docs' and exists (select 1 from public.merchants m
    where m.id::text = (storage.foldername(objects.name))[1] and (m.rep_id = auth.uid() or public.hub_is_admin())));
create policy merchant_docs_own_delete on storage.objects for delete to authenticated using (
  bucket_id = 'merchant-docs' and (objects.owner = auth.uid() or exists (select 1 from public.merchants m
    where m.id::text = (storage.foldername(objects.name))[1] and (m.rep_id = auth.uid() or public.hub_is_admin()))));

commit;
