-- ============================================================
-- 003 — New intelligence features:
--   * Financial Goals Planner   (financial_goals, goal_contributions)
--   * Financial Anomaly Alerts  (financial_alerts, user_profiles.alert_preferences)
--   * Cash-flow shortage alerts and proactive AI insights share
--     financial_alerts (kind = 'cash_flow' | 'insight') so every alert has
--     one lifecycle (new -> seen -> dismissed) and one de-duplication rule.
--
-- What-if simulations are never stored: they are computed on request and
-- never touch transactions, balances, budgets or savings.
--
-- Run once in the Supabase SQL editor AFTER 001 and 002. Safe to re-run.
-- Purely additive: no existing column or table is changed or dropped.
-- ============================================================

-- ------------------------------------------------------------
-- financial_goals: many goals per user (independent of the single
-- active round-up goal in savings_goals, which can be linked).
-- ------------------------------------------------------------
create table if not exists public.financial_goals (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null,
    name text not null check (char_length(name) between 1 and 60),
    icon text not null default '🎯',
    target_amount numeric not null check (target_amount > 0),
    target_date date not null,
    start_date date not null default current_date,
    initial_amount numeric not null default 0 check (initial_amount >= 0),
    linked_roundup_goal_id uuid,
    priority smallint not null default 3 check (priority between 1 and 5),
    status text not null default 'active'
        check (status in ('active', 'paused', 'achieved', 'archived')),
    achieved_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists financial_goals_user_status_idx
    on public.financial_goals (user_id, status);

alter table public.financial_goals enable row level security;

-- ------------------------------------------------------------
-- goal_contributions: what the user set aside (negative = withdrawal).
-- client_request_id makes a double-tapped "Add" idempotent.
-- ------------------------------------------------------------
create table if not exists public.goal_contributions (
    id uuid primary key default gen_random_uuid(),
    goal_id uuid not null references public.financial_goals(id) on delete cascade,
    user_id uuid not null,
    amount numeric not null check (amount <> 0),
    contributed_on date not null default current_date,
    note text check (note is null or char_length(note) <= 200),
    client_request_id text,
    created_at timestamptz not null default now()
);

create index if not exists goal_contributions_goal_idx
    on public.goal_contributions (goal_id, contributed_on);

-- Plain (non-partial) unique index so PostgREST upserts can target it;
-- NULL request ids never conflict.
create unique index if not exists goal_contributions_user_request_uniq
    on public.goal_contributions (user_id, client_request_id);

alter table public.goal_contributions enable row level security;

-- ------------------------------------------------------------
-- financial_alerts: anomalies, cash-flow shortages, goal warnings and
-- proactive insights. (user_id, dedupe_key) is unique, so the same
-- finding is stored once and only ever updated in place.
-- ------------------------------------------------------------
create table if not exists public.financial_alerts (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null,
    kind text not null check (kind in ('anomaly', 'cash_flow', 'goal', 'insight')),
    type text not null,
    severity text not null default 'low' check (severity in ('low', 'medium', 'high')),
    confidence real check (confidence is null or (confidence >= 0 and confidence <= 1)),
    title text not null,
    message text not null,
    evidence jsonb not null default '{}'::jsonb,
    narrative text,
    transaction_id uuid references public.raw_transactions(id) on delete cascade,
    period_key text,
    dedupe_key text not null,
    status text not null default 'new' check (status in ('new', 'seen', 'dismissed', 'expected')),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    seen_at timestamptz
);

create unique index if not exists financial_alerts_user_dedupe_uniq
    on public.financial_alerts (user_id, dedupe_key);

create index if not exists financial_alerts_user_new_idx
    on public.financial_alerts (user_id, created_at desc)
    where status = 'new';

create index if not exists financial_alerts_user_created_idx
    on public.financial_alerts (user_id, created_at desc);

alter table public.financial_alerts enable row level security;

-- ------------------------------------------------------------
-- user_profiles: anomaly alert preferences
--   {"sensitivity": "low|normal|high", "min_amount": 500,
--    "muted_types": [...], "muted_categories": [...],
--    "expected_merchants": [...]}
-- ------------------------------------------------------------
alter table public.user_profiles
    add column if not exists alert_preferences jsonb not null default '{}'::jsonb;
