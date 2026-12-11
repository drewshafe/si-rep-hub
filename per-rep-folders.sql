-- ShipInsure Rep Hub — every rep has their OWN Merchant Folders
-- Project: shipinsure-calculators (oiljklutlmtztascnkpm). Run in Supabase → SQL Editor → New query → Run.
-- Push the matching sb.js first (it reads calc / proposal links through config_get / merchant_get and
-- falls back to the old reads until this runs), then run this once. Safe to re-run.
--
-- What it changes
--   • Folders (merchants), their saves (merchant_assets), ROI calcs (configs) and uploaded docs
--     (storage bucket merchant-docs) are visible only to the rep who owns them, plus hub admins
--     (hub_admins, see hub-team-layout.sql), who can switch Merchant Folders to "All reps".
--   • Every folder and calc that exists today becomes the hub admin's (the other reps start empty).
--   • Folder names are unique per rep (two reps can each have an "Allbirds" folder).
--   • Signed-out visitors can no longer list or read these tables (until now they could read every
--     calc, its edit token and every folder's brief). Merchant links keep working through
--     exact-id functions: config_get, merchant_get (new), asset_get and update_config_by_token.
--
-- Safety: everything runs in one transaction, and the checks at the top stop it, changing
-- nothing, if there isn't exactly one hub admin with a sign-in account, or if the merchant
-- save-back function (update_config_by_token) isn't SECURITY DEFINER (merchant edits would break).
-- ────────────────────────────────────────────────────────────────────────────

begin;

-- 0) CHECKS
do $$
declare n int; sd boolean;
begin
  select count(*) into n from public.hub_admins;
  if n <> 1 then
    raise exception 'Expected exactly one hub admin, found %. Existing folders go to the hub admin, so add yourself to hub_admins (hub-team-layout.sql) first. Nothing changed.', n;
  end if;
  if not exists (select 1 from auth.users u join public.hub_admins a on lower(a.email) = lower(u.email)) then
    raise exception 'The hub admin has no sign-in account yet. Nothing changed.';
  end if;
  select bool_and(p.prosecdef) into sd from pg_proc p where p.proname = 'update_config_by_token' and p.pronamespace = 'public'::regnamespace;
  if sd is null then raise exception 'update_config_by_token() not found. Nothing changed.'; end if;
  if not sd then raise exception 'update_config_by_token() is not SECURITY DEFINER, so merchant calc edits would stop working. Nothing changed.'; end if;
end $$;

-- 1) OWNERS: rep_id = the rep who made it (set automatically on insert)
alter table public.merchants add column if not exists rep_id uuid;
alter table public.merchants alter column rep_id set default auth.uid();
alter table public.merchants add column if not exists rep_email text;
alter table public.merchants alter column rep_email set default (auth.jwt() ->> 'email');
alter table public.configs add column if not exists rep_id uuid;
alter table public.configs alter column rep_id set default auth.uid();

-- 2) EVERYTHING THAT EXISTS TODAY → the hub admin
with a as (select u.id, u.email from auth.users u join public.hub_admins h on lower(h.email) = lower(u.email) limit 1)
update public.merchants m set rep_id = a.id, rep_email = a.email from a;
with a as (select u.id from auth.users u join public.hub_admins h on lower(h.email) = lower(u.email) limit 1)
update public.configs c set rep_id = a.id from a;

-- 3) FOLDER NAMES: unique per rep instead of team-wide
do $$
declare r record;
begin
  for r in select conname from pg_constraint
           where conrelid = 'public.merchants'::regclass and contype = 'u' and pg_get_constraintdef(oid) ilike '%name%' loop
    execute format('alter table public.merchants drop constraint %I', r.conname);
  end loop;
  for r in select i.indexrelid::regclass::text as idx from pg_index i
           where i.indrelid = 'public.merchants'::regclass and i.indisunique and not i.indisprimary
             and pg_get_indexdef(i.indexrelid) ilike '%name%' loop
    execute 'drop index ' || r.idx;
  end loop;
end $$;
create unique index if not exists merchants_rep_name_key on public.merchants (rep_id, lower(name));

-- 4) ROW RULES: replace every existing policy on the three tables with the per-rep set
do $$
declare r record;
begin
  for r in select policyname, tablename from pg_policies
           where schemaname = 'public' and tablename in ('merchants', 'configs', 'merchant_assets') loop
    execute format('drop policy %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;
alter table public.merchants enable row level security;
alter table public.configs enable row level security;
alter table public.merchant_assets enable row level security;

revoke all on public.merchants, public.configs, public.merchant_assets from anon;
grant select, insert, update, delete on public.merchants, public.configs, public.merchant_assets to authenticated;

-- Folders: the owner, or a hub admin
create policy merchants_own_read   on public.merchants for select to authenticated using (rep_id = auth.uid() or public.hub_is_admin());
create policy merchants_own_insert on public.merchants for insert to authenticated with check (rep_id = auth.uid());
create policy merchants_own_update on public.merchants for update to authenticated
  using (rep_id = auth.uid() or public.hub_is_admin()) with check (rep_id = auth.uid() or public.hub_is_admin());
create policy merchants_own_delete on public.merchants for delete to authenticated using (rep_id = auth.uid() or public.hub_is_admin());

-- ROI calcs: the rep who made it, the owner of the folder it's filed in, or a hub admin
create policy configs_own_read on public.configs for select to authenticated using (
  rep_id = auth.uid() or public.hub_is_admin()
  or exists (select 1 from public.merchants m where m.id = configs.merchant_ref and m.rep_id = auth.uid()));
create policy configs_own_insert on public.configs for insert to authenticated with check (rep_id = auth.uid());
create policy configs_own_update on public.configs for update to authenticated
  using (rep_id = auth.uid() or public.hub_is_admin()
         or exists (select 1 from public.merchants m where m.id = configs.merchant_ref and m.rep_id = auth.uid()))
  with check (rep_id = auth.uid() or public.hub_is_admin()
         or exists (select 1 from public.merchants m where m.id = configs.merchant_ref and m.rep_id = auth.uid()));
create policy configs_own_delete on public.configs for delete to authenticated using (
  rep_id = auth.uid() or public.hub_is_admin()
  or exists (select 1 from public.merchants m where m.id = configs.merchant_ref and m.rep_id = auth.uid()));

-- Folder saves: whoever can see the folder (its owner, or a hub admin)
create policy merchant_assets_own_read on public.merchant_assets for select to authenticated using (
  exists (select 1 from public.merchants m where m.id = merchant_assets.merchant_ref and (m.rep_id = auth.uid() or public.hub_is_admin())));
create policy merchant_assets_own_insert on public.merchant_assets for insert to authenticated with check (
  rep_id = auth.uid()
  and exists (select 1 from public.merchants m where m.id = merchant_assets.merchant_ref and (m.rep_id = auth.uid() or public.hub_is_admin())));
create policy merchant_assets_own_update on public.merchant_assets for update to authenticated
  using (exists (select 1 from public.merchants m where m.id = merchant_assets.merchant_ref and (m.rep_id = auth.uid() or public.hub_is_admin())))
  with check (exists (select 1 from public.merchants m where m.id = merchant_assets.merchant_ref and (m.rep_id = auth.uid() or public.hub_is_admin())));
create policy merchant_assets_own_delete on public.merchant_assets for delete to authenticated using (
  exists (select 1 from public.merchants m where m.id = merchant_assets.merchant_ref and (m.rep_id = auth.uid() or public.hub_is_admin())));

-- 5) MERCHANT LINKS: read ONE calc / folder's branding by its exact id, signed in or not
create or replace function public.config_get(p_id text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.configs;
begin
  select * into r from public.configs where id::text = p_id;
  if not found then return null; end if;
  return jsonb_build_object('id', r.id, 'merchant', r.merchant, 'merchant_ref', r.merchant_ref, 'kind', r.kind, 'title', r.title,
    'data', r.data, 'logo_path', r.logo_path, 'updated_by', r.updated_by, 'updated_at', r.updated_at);
end $$;
revoke all on function public.config_get(text) from public;
grant execute on function public.config_get(text) to anon, authenticated;

create or replace function public.merchant_get(p_id text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.merchants;
begin
  select * into m from public.merchants where id::text = p_id;
  if not found then return null; end if;
  return jsonb_build_object('id', m.id, 'name', m.name, 'bld', m.bld, 'cb', m.cb, 'logo_path', m.logo_path, 'updated_at', m.updated_at);
end $$;
revoke all on function public.merchant_get(text) from public;
grant execute on function public.merchant_get(text) to anon, authenticated;

-- 6) UPLOADED DOCS (bucket merchant-docs, paths start with the folder id): same rule as the folder
-- (objects.name, not bare name: inside the merchants subquery a bare name means the folder's name.)
drop policy if exists merchant_docs_team_read    on storage.objects;
drop policy if exists merchant_docs_team_insert  on storage.objects;
drop policy if exists merchant_docs_owner_delete on storage.objects;
drop policy if exists merchant_docs_own_read     on storage.objects;
drop policy if exists merchant_docs_own_insert   on storage.objects;
drop policy if exists merchant_docs_own_delete   on storage.objects;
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
