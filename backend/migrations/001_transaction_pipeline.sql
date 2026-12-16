-- ============================================================
-- 001 — Transaction pipeline: rule-based extraction metadata,
-- debit/credit direction, merchant normalization, categorization
-- provenance, and the two lookup tables the categorizer uses.
--
-- Run once in the Supabase SQL editor. Safe to re-run (IF NOT EXISTS).
-- Existing rows are all spends, so `direction` defaults to 'debit'.
-- ============================================================

alter table public.raw_transactions
    add column if not exists direction text not null default 'debit',
    add column if not exists currency text,
    add column if not exists merchant_key text,
    add column if not exists counterparty_type text,
    add column if not exists payment_method text,
    add column if not exists reference_id text,
    add column if not exists account_masked text,
    add column if not exists description text,
    add column if not exists transaction_time time,
    add column if not exists extraction_method text,
    add column if not exists category_confidence real,
    add column if not exists category_source text;

do $$
begin
    if not exists (
        select 1 from pg_constraint where conname = 'raw_transactions_direction_check'
    ) then
        alter table public.raw_transactions
            add constraint raw_transactions_direction_check
            check (direction in ('debit', 'credit'));
    end if;
end $$;

create index if not exists raw_transactions_user_reference_idx
    on public.raw_transactions (user_id, reference_id)
    where reference_id is not null;

create index if not exists raw_transactions_user_fingerprint_idx
    on public.raw_transactions (user_id, fingerprint);

create index if not exists raw_transactions_user_merchant_key_idx
    on public.raw_transactions (user_id, merchant_key);

-- Global merchant -> category cache. Only real merchants (never
-- individual people) are written here, so it holds no personal data.
-- One AI call per merchant, ever, shared across all users.
create table if not exists public.merchant_category_cache (
    merchant_key text primary key,
    category text not null,
    confidence real not null default 0,
    model text,
    updated_at timestamptz not null default now()
);

-- Per-user manual category corrections; always win over everything else.
create table if not exists public.user_category_overrides (
    user_id uuid not null,
    merchant_key text not null,
    category text not null,
    updated_at timestamptz not null default now(),
    primary key (user_id, merchant_key)
);

-- Backend uses the service-role key (bypasses RLS). Enabling RLS with no
-- policies keeps these tables unreadable from the app's anon key.
alter table public.merchant_category_cache enable row level security;
alter table public.user_category_overrides enable row level security;
