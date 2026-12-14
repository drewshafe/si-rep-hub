-- Portfolio calculator (merchant groups, Phase 2). Run once in Supabase › SQL Editor. Safe to re-run.
--
-- 1) A group's portfolio saves as a calc with kind 'portfolio' (si-roi-calculator/portfolio.html).
--    If configs has a check on kind, widen it; nothing else about configs changes.
-- 2) A group link is the portfolio + one calc per brand, so short links hold up to 16 calcs (was 8).
--
-- Nothing saved changes: existing calcs, links and short links keep working as they are.

begin;

-- 1) configs.kind: drop any check that limits it (portfolio.html only writes 'portfolio' and 'proposal').
do $$
declare c record;
begin
  for c in
    select con.conname
    from pg_constraint con
    join pg_class t on t.oid = con.conrelid
    join pg_namespace n on n.oid = t.relnamespace
    where n.nspname = 'public' and t.relname = 'configs' and con.contype = 'c'
      and pg_get_constraintdef(con.oid) ilike '%kind%'
  loop
    execute format('alter table public.configs drop constraint %I', c.conname);
  end loop;
end $$;

-- 2) Short links: up to 16 calcs.
alter table public.short_links drop constraint if exists short_links_ids_ok;
alter table public.short_links add constraint short_links_ids_ok check (cardinality(ids) between 1 and 16);

commit;
