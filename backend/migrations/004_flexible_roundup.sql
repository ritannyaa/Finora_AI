-- ============================================================
-- 004 — Flexible round-up intervals:
--   * savings_goals.roundup_level accepts any whole-rupee interval from
--     ₹5 to ₹1000 (presets ₹10 / ₹50 / ₹100 or a custom amount), instead
--     of only 10 / 50 / 100.
--
-- Refund reversals need no schema change: a reversed round-up is stored as
-- status = 'skipped', skip_reason = 'refunded' (allowed since 002).
--
-- Run once in the Supabase SQL editor AFTER 001, 002 and 003. Safe to re-run.
-- Existing goals and round-ups are untouched (all current levels are in range).
-- ============================================================

do $$
declare
    r record;
begin
    -- The base table predates these migrations and may restrict the level
    -- to 10 / 50 / 100: drop any check that mentions roundup_level.
    for r in
        select c.conname
        from pg_constraint c
        where c.conrelid = 'public.savings_goals'::regclass
          and c.contype = 'c'
          and c.conname <> 'savings_goals_roundup_level_check'
          and pg_get_constraintdef(c.oid) ilike '%roundup_level%'
    loop
        execute format('alter table public.savings_goals drop constraint %I', r.conname);
    end loop;

    -- Whole rupees only.
    if exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'savings_goals'
          and column_name = 'roundup_level'
          and data_type not in ('integer', 'smallint', 'bigint')
    ) then
        alter table public.savings_goals
            alter column roundup_level type integer using round(roundup_level::numeric)::integer;
    end if;

    if not exists (select 1 from pg_constraint where conname = 'savings_goals_roundup_level_check') then
        alter table public.savings_goals
            add constraint savings_goals_roundup_level_check
            check (roundup_level between 5 and 1000);
    end if;
end $$;
