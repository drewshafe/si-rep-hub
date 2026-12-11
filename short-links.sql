-- Short merchant links for ROI calcs:  drewshafe.github.io/si-roi-calculator/allbirds-7k2q
--
-- Run once in Supabase → SQL Editor (after per-rep-folders.sql). Safe to re-run.
--
-- What it adds
--   • short_links: a short name ("allbirds-7k2q") → one ROI calc (merchant can save changes, like the
--     long ?id=&t= link) or several calcs (the coverage-options tabs, each with its own save button).
--     The random code at the end is what keeps a link private: whoever has the link can open it,
--     and for a single calc save changes to it, so names alone are never enough.
--   • short_link_get(slug): what the merchant's page calls to open a short link. Signed-out
--     visitors can only look up a link they already have; they can't list the table.
--   • Reps see and make short links for calcs they can see (their own, or a hub admin: anyone's).
--
-- Nothing existing changes: every link already sent keeps working.

begin;

create table if not exists public.short_links (
  slug         text primary key,
  ids          text[] not null,
  params       text not null default '',
  merchant_ref text,
  rep_id       uuid not null default auth.uid(),
  created_at   timestamptz not null default now(),
  constraint short_links_slug_ok   check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(slug) between 3 and 80),
  constraint short_links_ids_ok    check (cardinality(ids) between 1 and 8),
  constraint short_links_params_ok check (length(params) <= 300)
);
create index if not exists short_links_merchant_idx on public.short_links (merchant_ref);

alter table public.short_links enable row level security;
revoke all on public.short_links from anon;
grant select, insert, update, delete on public.short_links to authenticated;

drop policy if exists short_links_read   on public.short_links;
drop policy if exists short_links_insert on public.short_links;
drop policy if exists short_links_update on public.short_links;
drop policy if exists short_links_delete on public.short_links;

create policy short_links_read on public.short_links for select to authenticated
  using (rep_id = auth.uid() or public.hub_is_admin());
-- A rep can only point a link at calcs they can see (the configs rules apply inside the check).
create policy short_links_insert on public.short_links for insert to authenticated
  with check (rep_id = auth.uid()
    and (select count(*) from public.configs c where c.id::text = any (ids)) = cardinality(ids));
create policy short_links_update on public.short_links for update to authenticated
  using (rep_id = auth.uid() or public.hub_is_admin())
  with check ((select count(*) from public.configs c where c.id::text = any (ids)) = cardinality(ids));
create policy short_links_delete on public.short_links for delete to authenticated
  using (rep_id = auth.uid() or public.hub_is_admin());

-- Open a short link: the calc ids, any extra link settings, and the save keys (the same key a long
-- link carries in &t=): 'token' for a single calc, 'tokens' (same order as ids) so each tab of an
-- options link can be saved on its own.
create or replace function public.short_link_get(p_slug text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.short_links;
begin
  select * into s from public.short_links where slug = lower(trim(p_slug));
  if not found then return null; end if;
  return jsonb_build_object(
    'ids', to_jsonb(s.ids),
    'params', s.params,
    'token', case when cardinality(s.ids) = 1
               then (select c.edit_token::text from public.configs c where c.id::text = s.ids[1]) end,
    'tokens', (select coalesce(jsonb_agg((select c.edit_token::text from public.configs c where c.id::text = i.id) order by i.n), '[]'::jsonb)
               from unnest(s.ids) with ordinality as i(id, n)));
end $$;
revoke all on function public.short_link_get(text) from public;
grant execute on function public.short_link_get(text) to anon, authenticated;

commit;
