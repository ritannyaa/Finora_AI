-- ============================================================
-- 002 — Enhancements to existing features:
--   * merchant identity (raw text, match method, confidence) + parsed balance
--   * transaction review inbox (flags, duplicate / refund links)
--   * Budget Coach cash-flow settings on user_profiles
--   * Subscription Killer: identity, kind, confirmation, trials, price
--     changes, missed / failed payments, confidence
--   * Round-up savings: pause, thresholds, caps, reminders, goal history,
--     idempotent round-ups and a recorded transfer flow
--
-- Run once in the Supabase SQL editor AFTER 001. Safe to re-run.
-- Purely additive: no existing column is dropped or renamed.
-- ============================================================

-- ------------------------------------------------------------
-- raw_transactions
-- ------------------------------------------------------------
alter table public.raw_transactions
    add column if not exists merchant_raw text,
    add column if not exists merchant_match_method text,
    add column if not exists merchant_confidence real,
    add column if not exists balance_after numeric,
    add column if not exists review_status text,
    add column if not exists review_reasons text[] not null default '{}',
    add column if not exists review_details jsonb,
    add column if not exists reviewed_at timestamptz,
    add column if not exists duplicate_of uuid,
    add column if not exists refund_of uuid,
    add column if not exists is_refund boolean not null default false;

do $$
begin
    if not exists (select 1 from pg_constraint where conname = 'raw_transactions_review_status_check') then
        alter table public.raw_transactions
            add constraint raw_transactions_review_status_check
            check (review_status is null or review_status in ('pending', 'confirmed', 'dismissed', 'corrected'));
    end if;
end $$;

create index if not exists raw_transactions_review_pending_idx
    on public.raw_transactions (user_id)
    where review_status = 'pending';

create index if not exists raw_transactions_user_date_idx
    on public.raw_transactions (user_id, transaction_date);

-- ------------------------------------------------------------
-- user_category_overrides: a user can also rename a merchant
-- ------------------------------------------------------------
alter table public.user_category_overrides
    add column if not exists display_name text;
alter table public.user_category_overrides
    alter column category drop not null;

-- ------------------------------------------------------------
-- user_profiles: Budget Coach cash-flow settings (all optional)
-- ------------------------------------------------------------
alter table public.user_profiles
    add column if not exists pay_day smallint,
    add column if not exists emergency_buffer numeric,
    add column if not exists manual_balance numeric,
    add column if not exists manual_balance_at timestamptz;

do $$
begin
    if not exists (select 1 from pg_constraint where conname = 'user_profiles_pay_day_check') then
        alter table public.user_profiles
            add constraint user_profiles_pay_day_check
            check (pay_day is null or pay_day between 1 and 31);
    end if;
    if not exists (select 1 from pg_constraint where conname = 'user_profiles_emergency_buffer_check') then
        alter table public.user_profiles
            add constraint user_profiles_emergency_buffer_check
            check (emergency_buffer is null or emergency_buffer >= 0);
    end if;
end $$;

-- ------------------------------------------------------------
-- subscriptions
-- ------------------------------------------------------------
alter table public.subscriptions
    add column if not exists merchant_key text,
    add column if not exists kind text not null default 'subscription',
    add column if not exists user_status text not null default 'detected',
    add column if not exists confidence real,
    add column if not exists payment_status text not null default 'ok',
    add column if not exists trial_started_at date,
    add column if not exists trial_converted_at date,
    add column if not exists previous_amount numeric,
    add column if not exists price_changed_at date,
    add column if not exists last_failed_at timestamptz,
    add column if not exists last_failed_amount numeric;

do $$
begin
    if not exists (select 1 from pg_constraint where conname = 'subscriptions_kind_check') then
        alter table public.subscriptions
            add constraint subscriptions_kind_check check (kind in ('subscription', 'bill'));
    end if;
    if not exists (select 1 from pg_constraint where conname = 'subscriptions_user_status_check') then
        alter table public.subscriptions
            add constraint subscriptions_user_status_check
            check (user_status in ('detected', 'confirmed', 'dismissed'));
    end if;
    if not exists (select 1 from pg_constraint where conname = 'subscriptions_payment_status_check') then
        alter table public.subscriptions
            add constraint subscriptions_payment_status_check
            check (payment_status in ('ok', 'missed', 'failed', 'trial'));
    end if;
end $$;

create index if not exists subscriptions_user_merchant_key_idx
    on public.subscriptions (user_id, merchant_key);

-- ------------------------------------------------------------
-- savings_goals: settings + keep history (one ACTIVE goal per user)
-- ------------------------------------------------------------
alter table public.savings_goals
    add column if not exists is_paused boolean not null default false,
    add column if not exists pause_windows jsonb not null default '[]'::jsonb,
    add column if not exists min_transfer_amount numeric,
    add column if not exists max_monthly_roundup numeric,
    add column if not exists low_balance_threshold numeric,
    add column if not exists reminder_enabled boolean not null default false,
    add column if not exists reminder_weekday smallint,
    add column if not exists archived_at timestamptz,
    add column if not exists last_swept_at timestamptz;

do $$
begin
    if not exists (select 1 from pg_constraint where conname = 'savings_goals_amounts_check') then
        alter table public.savings_goals
            add constraint savings_goals_amounts_check check (
                (min_transfer_amount is null or min_transfer_amount >= 0)
                and (max_monthly_roundup is null or max_monthly_roundup >= 0)
                and (low_balance_threshold is null or low_balance_threshold >= 0)
                and (reminder_weekday is null or reminder_weekday between 0 and 6)
            );
    end if;
end $$;

-- Replace any unique constraint / index on (user_id) alone with a partial
-- unique index on active goals, so archived goals can be kept.
do $$
declare
    r record;
begin
    for r in
        select c.conname
        from pg_constraint c
        where c.conrelid = 'public.savings_goals'::regclass
          and c.contype = 'u'
          and c.conkey = array[(
              select attnum from pg_attribute
              where attrelid = 'public.savings_goals'::regclass and attname = 'user_id'
          )]::smallint[]
    loop
        execute format('alter table public.savings_goals drop constraint %I', r.conname);
    end loop;

    for r in
        select i.relname as idxname
        from pg_index x
        join pg_class i on i.oid = x.indexrelid
        where x.indrelid = 'public.savings_goals'::regclass
          and x.indisunique and not x.indisprimary
          and x.indpred is null
          and x.indkey::text = (
              select attnum::text from pg_attribute
              where attrelid = 'public.savings_goals'::regclass and attname = 'user_id'
          )
    loop
        execute format('drop index if exists public.%I', r.idxname);
    end loop;
end $$;

create unique index if not exists savings_goals_one_active_per_user
    on public.savings_goals (user_id)
    where is_active;

-- ------------------------------------------------------------
-- roundups: status, link to a transfer, idempotency per transaction
-- ------------------------------------------------------------
alter table public.roundups
    add column if not exists status text not null default 'saved',
    add column if not exists skip_reason text,
    add column if not exists transfer_id uuid,
    add column if not exists transaction_date date;

do $$
begin
    if not exists (select 1 from pg_constraint where conname = 'roundups_status_check') then
        alter table public.roundups
            add constraint roundups_status_check check (status in ('saved', 'skipped'));
    end if;
end $$;

-- Remove historical double round-ups (keep the earliest) before enforcing uniqueness.
delete from public.roundups r
using public.roundups older
where r.transaction_id is not null
  and r.user_id = older.user_id
  and r.transaction_id = older.transaction_id
  and (r.created_at, r.id::text) > (older.created_at, older.id::text);

-- Not partial on purpose: PostgREST upserts (on_conflict=user_id,transaction_id)
-- need a plain unique index. NULL transaction_ids (manual round-ups) stay
-- allowed because NULLs never conflict.
create unique index if not exists roundups_user_transaction_uniq
    on public.roundups (user_id, transaction_id);

create index if not exists roundups_user_transfer_idx
    on public.roundups (user_id, transfer_id);

-- Deleting a (duplicate) transaction must never be blocked by its round-up.
do $$
declare
    r record;
begin
    for r in
        select c.conname
        from pg_constraint c
        where c.conrelid = 'public.roundups'::regclass
          and c.contype = 'f'
          and c.confrelid = 'public.raw_transactions'::regclass
          and c.confdeltype <> 'n'   -- not already ON DELETE SET NULL
    loop
        execute format('alter table public.roundups drop constraint %I', r.conname);
        execute format(
            'alter table public.roundups add constraint %I foreign key (transaction_id) '
            'references public.raw_transactions(id) on delete set null', r.conname);
    end loop;
end $$;

-- ------------------------------------------------------------
-- savings_transfers: the record behind every "I transferred it" confirmation
-- ------------------------------------------------------------
create table if not exists public.savings_transfers (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null,
    goal_id uuid,
    amount numeric not null check (amount > 0),
    status text not null default 'pending' check (status in ('pending', 'confirmed', 'cancelled')),
    created_at timestamptz not null default now(),
    confirmed_at timestamptz,
    reconciled_transaction_id uuid,
    suggested_transaction_id uuid,
    note text
);

create unique index if not exists savings_transfers_one_pending_per_user
    on public.savings_transfers (user_id)
    where status = 'pending';

create index if not exists savings_transfers_user_idx
    on public.savings_transfers (user_id, created_at desc);

alter table public.savings_transfers enable row level security;

-- ------------------------------------------------------------
-- Atomic transfer operations (called by the backend via .rpc()).
-- Each runs in a single transaction; the goal row is locked so two
-- concurrent confirmations can never double-count.
-- ------------------------------------------------------------
create or replace function public.initiate_savings_transfer(p_user_id uuid, p_goal_id uuid)
returns public.savings_transfers
language plpgsql
as $$
declare
    t public.savings_transfers;
    v_amount numeric;
begin
    perform 1 from public.savings_goals
        where id = p_goal_id and user_id = p_user_id and is_active
        for update;
    if not found then
        raise exception 'no_active_goal';
    end if;

    select * into t from public.savings_transfers
        where user_id = p_user_id and status = 'pending';
    if found then
        return t;  -- idempotent: one open transfer at a time
    end if;

    select coalesce(sum(roundup_saved), 0) into v_amount
        from public.roundups
        where user_id = p_user_id and status = 'saved' and transfer_id is null;
    if v_amount <= 0 then
        raise exception 'nothing_to_transfer';
    end if;

    insert into public.savings_transfers (user_id, goal_id, amount, status)
        values (p_user_id, p_goal_id, round(v_amount, 2), 'pending')
        returning * into t;

    update public.roundups set transfer_id = t.id
        where user_id = p_user_id and status = 'saved' and transfer_id is null;

    return t;
end $$;

create or replace function public.confirm_savings_transfer(
    p_user_id uuid, p_transfer_id uuid, p_reconciled_transaction_id uuid default null
)
returns public.savings_transfers
language plpgsql
as $$
declare
    t public.savings_transfers;
begin
    select * into t from public.savings_transfers
        where id = p_transfer_id and user_id = p_user_id
        for update;
    if not found then
        raise exception 'transfer_not_found';
    end if;
    if t.status = 'confirmed' then
        return t;  -- idempotent
    end if;
    if t.status <> 'pending' then
        raise exception 'transfer_not_pending';
    end if;

    perform 1 from public.savings_goals where id = t.goal_id for update;

    update public.savings_transfers
        set status = 'confirmed',
            confirmed_at = now(),
            reconciled_transaction_id = coalesce(p_reconciled_transaction_id, reconciled_transaction_id)
        where id = t.id
        returning * into t;

    update public.savings_goals
        set current_amount = coalesce(current_amount, 0) + t.amount,
            last_swept_at = now(),
            updated_at = now()
        where id = t.goal_id;

    return t;
end $$;

create or replace function public.cancel_savings_transfer(p_user_id uuid, p_transfer_id uuid)
returns public.savings_transfers
language plpgsql
as $$
declare
    t public.savings_transfers;
begin
    select * into t from public.savings_transfers
        where id = p_transfer_id and user_id = p_user_id
        for update;
    if not found then
        raise exception 'transfer_not_found';
    end if;
    if t.status <> 'pending' then
        return t;
    end if;

    update public.roundups set transfer_id = null
        where user_id = p_user_id and transfer_id = t.id;

    update public.savings_transfers set status = 'cancelled'
        where id = t.id
        returning * into t;
    return t;
end $$;

revoke all on function public.initiate_savings_transfer(uuid, uuid) from public, anon, authenticated;
revoke all on function public.confirm_savings_transfer(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function public.cancel_savings_transfer(uuid, uuid) from public, anon, authenticated;
-- The backend calls these with the service-role key; grant it explicitly
-- rather than relying on the project's default privileges.
grant execute on function public.initiate_savings_transfer(uuid, uuid) to service_role;
grant execute on function public.confirm_savings_transfer(uuid, uuid, uuid) to service_role;
grant execute on function public.cancel_savings_transfer(uuid, uuid) to service_role;

-- ------------------------------------------------------------
-- Backfill: progress now counts confirmed transfers only.
-- Round-ups recorded up to each goal's last sweep become one confirmed
-- "legacy" transfer; everything after stays pending. Runs once per goal.
-- ------------------------------------------------------------
do $$
declare
    g record;
    v_amount numeric;
    v_transfer uuid;
begin
    for g in select * from public.savings_goals loop
        if exists (select 1 from public.savings_transfers where goal_id = g.id) then
            continue;  -- already migrated
        end if;

        v_amount := 0;
        if g.last_swept_at is not null then
            select coalesce(sum(roundup_saved), 0) into v_amount
                from public.roundups
                where goal_id = g.id and transfer_id is null and created_at <= g.last_swept_at;
        end if;

        if v_amount > 0 then
            insert into public.savings_transfers (user_id, goal_id, amount, status, created_at, confirmed_at, note)
                values (g.user_id, g.id, round(v_amount, 2), 'confirmed', g.last_swept_at, g.last_swept_at,
                        'legacy sweep (migration 002)')
                returning id into v_transfer;
            update public.roundups set transfer_id = v_transfer
                where goal_id = g.id and transfer_id is null and created_at <= g.last_swept_at;
        end if;

        update public.savings_goals set current_amount = round(v_amount, 2) where id = g.id;
    end loop;
end $$;

-- Round-ups recorded before this migration: fill transaction_date from the transaction.
update public.roundups r
    set transaction_date = t.transaction_date
    from public.raw_transactions t
    where r.transaction_id = t.id and r.transaction_date is null;
