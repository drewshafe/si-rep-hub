-- ShipInsure Rep Hub — Merchant groups (multi-brand prospects), Phase 1
-- Project: shipinsure-calculators (oiljklutlmtztascnkpm). Run once in Supabase → SQL Editor. Safe to re-run.
--
-- What it adds (nothing existing changes: every folder stays a standalone brand)
--   • merchants.kind       'brand' (default) or 'group'. A group is a merchants row, so it gets a Brand kit,
--                          docs, brief, layout and per-rep access like any folder.
--   • merchants.group_ref  the group a brand belongs to (empty = standalone). Deleting a group leaves
--                          its brands as standalone folders.
--   • A check that a group can't sit inside another group, a brand only joins a group, and a brand
--     joins only a group owned by the same rep (hub admins can link any).
-- ────────────────────────────────────────────────────────────────────────────
begin;

alter table public.merchants add column if not exists kind text not null default 'brand';
alter table public.merchants drop constraint if exists merchants_kind_ok;
alter table public.merchants add constraint merchants_kind_ok check (kind in ('brand', 'group'));

-- group_ref takes the same type as merchants.id.
do $$
declare t text;
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'merchants' and column_name = 'group_ref') then
    select format_type(atttypid, atttypmod) into t
      from pg_attribute where attrelid = 'public.merchants'::regclass and attname = 'id';
    execute format('alter table public.merchants add column group_ref %s references public.merchants(id) on delete set null', t);
  end if;
end $$;
create index if not exists merchants_group_idx on public.merchants (group_ref);

create or replace function public.merchants_group_check()
returns trigger language plpgsql security definer set search_path = public as $$
declare g public.merchants;
begin
  if new.group_ref is not null then
    if new.kind = 'group' then raise exception 'A group can''t be inside another group'; end if;
    if new.group_ref = new.id then raise exception 'A folder can''t be its own group'; end if;
    select * into g from public.merchants where id = new.group_ref;
    if not found or g.kind <> 'group' then raise exception 'That folder isn''t a group'; end if;
    if g.rep_id is distinct from new.rep_id and not public.hub_is_admin() then
      raise exception 'A brand can only join a group owned by the same rep';
    end if;
  end if;
  if tg_op = 'UPDATE' and old.kind = 'group' and new.kind <> 'group'
     and exists (select 1 from public.merchants where group_ref = new.id) then
    raise exception 'Remove the group''s brands before turning it into a brand';
  end if;
  return new;
end $$;
drop trigger if exists merchants_group_check on public.merchants;
create trigger merchants_group_check before insert or update of kind, group_ref on public.merchants
  for each row execute function public.merchants_group_check();

commit;
