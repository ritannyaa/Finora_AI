"""
Budget Coach Service — Calculate budget progress and daily safe limits.
"""

import os
import sys
from datetime import date, datetime, timedelta
from statistics import median
from typing import Dict, List, Optional, Set, Tuple
from calendar import monthrange

from dateutil.relativedelta import relativedelta

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase

# Money that leaves the account but is not spending:
#   card_payment — paying the card bill; the card purchases are already counted
SPEND_EXCLUDED_KEYS = {'card_payment'}
INCOME_LOOKBACK_MONTHS = 4
INCOME_PERIOD_MAX_DAYS = 45     # beyond this, budget to month end instead of next payday
BALANCE_STALE_DAYS = 7
BALANCE_ACCOUNT_MAX_AGE_DAYS = 30
BILL_PAID_TOLERANCE_DAYS = 3


def _d(v) -> Optional[date]:
    if isinstance(v, datetime):
        return v.date()
    if isinstance(v, date):
        return v
    try:
        return date.fromisoformat(str(v)[:10])
    except (TypeError, ValueError):
        return None


def _amt(row: Dict) -> float:
    try:
        return float(row.get('amount') or 0)
    except (TypeError, ValueError):
        return 0.0


# ------------------------------------------------------------
# Pure calculations (no I/O) — unit tested
# ------------------------------------------------------------

def counted_debit(row: Dict, excluded_ids: Set[str]) -> bool:
    """Is this row real spending? Not a card bill payment, not a reconciled
    savings transfer, not an unresolved probable duplicate of another row."""
    if row.get('direction', 'debit') != 'debit' or _amt(row) <= 0:
        return False
    if row.get('merchant_key') in SPEND_EXCLUDED_KEYS:
        return False
    if row.get('id') and row['id'] in excluded_ids:
        return False
    if row.get('duplicate_of') and row.get('review_status') == 'pending':
        return False  # the original is counted; this one awaits review
    return True


def aggregate_spending(rows: List[Dict], excluded_ids: Set[str],
                       origin_categories: Optional[Dict[str, str]] = None) -> Dict[str, float]:
    """
    {category: net spend}. Refunds linked to their purchase (refund_of) are
    netted against that purchase's category; totals never go below zero.
    origin_categories: {debit_id: category} for refunded purchases outside `rows`.
    """
    spending: Dict[str, float] = {}
    by_id = {r['id']: r for r in rows if r.get('id')}
    origin_categories = origin_categories or {}
    for r in rows:
        if counted_debit(r, excluded_ids):
            cat = r.get('category') or 'other'
            spending[cat] = spending.get(cat, 0) + _amt(r)
    for r in rows:
        if r.get('direction') != 'credit' or not r.get('refund_of'):
            continue
        origin = by_id.get(r['refund_of'])
        cat = (origin or {}).get('category') or origin_categories.get(r['refund_of'])
        if cat and cat in spending:
            spending[cat] = max(0.0, spending[cat] - _amt(r))
    return {k: round(v, 2) for k, v in spending.items()}


def detect_income(income_rows: List[Dict], profile: Dict, today: date) -> Dict:
    """
    Expected income and its timing. Salary credits (merchant_key 'salary') win;
    otherwise the income-category payer that recurs in 2+ months with the
    largest typical amount. profile.pay_day / monthly_income are the user's
    own settings and override / back up detection. Never invents a date.
    """
    rows = [r for r in income_rows if r.get('direction') == 'credit' and not r.get('is_refund') and _d(r.get('transaction_date'))]
    salary = [r for r in rows if r.get('merchant_key') == 'salary']
    if not salary:
        groups: Dict[str, List[Dict]] = {}
        for r in rows:
            if r.get('category') == 'income' and r.get('merchant_key') not in ('interest', 'cashback', 'dividend'):
                groups.setdefault(r.get('merchant_key') or 'unknown', []).append(r)
        recurring = [g for g in groups.values() if len({_d(r['transaction_date']).strftime('%Y-%m') for r in g}) >= 2]
        if recurring:
            salary = max(recurring, key=lambda g: median(_amt(r) for r in g))

    detected_day = None
    detected_amount = None
    if salary:
        months = {_d(r['transaction_date']).strftime('%Y-%m') for r in salary}
        if len(months) >= 2:
            detected_day = int(median(_d(r['transaction_date']).day for r in salary))
        # one income event per month (split credits summed)
        per_month: Dict[str, float] = {}
        for r in salary:
            k = _d(r['transaction_date']).strftime('%Y-%m')
            per_month[k] = per_month.get(k, 0) + _amt(r)
        detected_amount = round(median(per_month.values()), 2)

    pay_day = profile.get('pay_day') or detected_day
    expected = detected_amount or (float(profile['monthly_income']) if profile.get('monthly_income') else None)
    source = 'detected' if detected_amount else ('profile' if expected else None)

    month_start = today.replace(day=1)
    received = round(sum(_amt(r) for r in rows if _d(r['transaction_date']) >= month_start
                         and (r.get('category') == 'income' or r.get('merchant_key') == 'salary')), 2)
    salary_this_month = any(_d(r['transaction_date']) >= month_start for r in salary)

    next_income = None
    if pay_day:
        this_month_day = min(int(pay_day), monthrange(today.year, today.month)[1])
        candidate = today.replace(day=this_month_day)
        # Roll to next month once this month's pay day has passed or this
        # month's salary has already arrived (early payment included).
        if candidate < today or salary_this_month:
            nm = month_start + relativedelta(months=1)
            candidate = nm.replace(day=min(int(pay_day), monthrange(nm.year, nm.month)[1]))
        next_income = candidate

    return {
        'expected_amount': expected,
        'received_this_month': received,
        'pay_day': pay_day,
        'pay_day_source': 'profile' if profile.get('pay_day') else ('detected' if detected_day else None),
        'next_income_date': next_income.isoformat() if next_income else None,
        'source': source,
    }


def _sub_matches(row: Dict, sub: Dict) -> bool:
    if sub.get('merchant_key') and row.get('merchant_key'):
        return row['merchant_key'] == sub['merchant_key']
    return (row.get('raw_text') or '').strip().lower() == (sub.get('merchant') or '')


def upcoming_bills(subs: List[Dict], month_rows: List[Dict], today: date, period_end: date) -> List[Dict]:
    """
    Commitments still to be paid between today and period_end. A bill whose
    charge for this cycle already appears (a debit after its last_seen) is
    skipped, so nothing is counted both as paid and as upcoming. A bill due
    a few days ago but not yet paid (within its grace period) is 'due'.
    """
    from backend.services.subscription_killer import INTERVALS, counts_as_commitment
    out = []
    for sub in subs:
        if not counts_as_commitment(sub):
            continue
        nxt = _d(sub.get('next_expected_date'))
        interval = sub.get('interval_type') or 'monthly'
        spec = INTERVALS.get(interval)
        if not nxt or not spec:
            continue
        last_seen = _d(sub.get('last_seen')) or date.min
        paid_since = [r for r in month_rows if r.get('direction', 'debit') == 'debit'
                      and _sub_matches(r, sub) and (_d(r.get('transaction_date')) or date.min) > last_seen]
        if paid_since:
            # this cycle is paid; the next one may still fall inside the period
            nxt = nxt + spec['step']
        d = nxt
        while d <= period_end:
            if d >= today or (today - d).days <= spec['grace']:
                out.append({
                    'subscription_id': sub.get('id'),
                    'name': (sub.get('merchant') or '').title(),
                    'kind': sub.get('kind', 'subscription'),
                    'amount': round(float(sub.get('estimated_amount') or 0), 2),
                    'due_date': d.isoformat(),
                    'status': 'due' if d < today else 'upcoming',
                })
            d = d + spec['step']
    out.sort(key=lambda b: b['due_date'])
    return out


def mark_day_end_balances(rows: List[Dict]) -> None:
    """
    When several rows share an account, date and time and there is no
    created_at to order them, mark the one holding the day's final balance.
    Each row's opening balance (balance_after undoing its own amount) equals
    the previous row's balance_after, so the final row is the one no other
    row continues from. Sets created_at to '~' (sorts last) on that row.
    """
    groups: Dict[tuple, List[Dict]] = {}
    for r in rows:
        if r.get('created_at') or r.get('balance_after') is None:
            continue
        key = (r.get('account_masked') or 'primary', str(r.get('transaction_date')), str(r.get('transaction_time') or ''))
        groups.setdefault(key, []).append(r)
    for group in groups.values():
        if len(group) < 2:
            continue
        def opening(r):
            b, a = float(r['balance_after']), _amt(r)
            return round(b + a if r.get('direction') == 'debit' else b - a, 2)
        openings = [opening(r) for r in group]
        ends = [r for r in group
                if sum(1 for o in openings if o == round(float(r['balance_after']), 2)) == 0]
        if len(ends) == 1:
            ends[0]['created_at'] = '~'


def resolve_balance(balance_rows: List[Dict], later_rows: List[Dict], profile: Dict,
                    today: date) -> Optional[Dict]:
    """
    Current balance from the most recent balance printed on a statement/SMS
    per account, moved forward by transactions dated after it. A manual
    balance the user entered wins when it is newer. None if nothing is known.
    """
    latest: Dict[str, Dict] = {}
    for r in balance_rows:
        if r.get('balance_after') is None or not _d(r.get('transaction_date')):
            continue
        acct = r.get('account_masked') or 'primary'
        key = (_d(r['transaction_date']), str(r.get('transaction_time') or ''), str(r.get('created_at') or ''))
        if acct not in latest or key > latest[acct]['_key']:
            latest[acct] = {**r, '_key': key}

    accounts = []
    for acct, r in latest.items():
        as_of = _d(r['transaction_date'])
        if (today - as_of).days > BALANCE_ACCOUNT_MAX_AGE_DAYS:
            continue
        bal = float(r['balance_after'])
        for t in later_rows:
            td = _d(t.get('transaction_date'))
            same_acct = (t.get('account_masked') or 'primary') == acct or len(latest) == 1
            if td and td > as_of and same_acct:
                bal += _amt(t) if t.get('direction') == 'credit' else -_amt(t)
        accounts.append({'account': None if acct == 'primary' else acct,
                         'balance': round(bal, 2), 'as_of': as_of.isoformat()})

    manual_at = _d(profile.get('manual_balance_at'))
    if profile.get('manual_balance') is not None and manual_at:
        newest_parsed = max((_d(a['as_of']) for a in accounts), default=None)
        if newest_parsed is None or manual_at >= newest_parsed:
            bal = float(profile['manual_balance'])
            for t in later_rows:
                td = _d(t.get('transaction_date'))
                if td and td > manual_at:
                    bal += _amt(t) if t.get('direction') == 'credit' else -_amt(t)
            return {'amount': round(bal, 2), 'as_of': manual_at.isoformat(), 'source': 'manual',
                    'stale': (today - manual_at).days > BALANCE_STALE_DAYS, 'accounts': []}

    if not accounts:
        return None
    oldest = min(_d(a['as_of']) for a in accounts)
    return {'amount': round(sum(a['balance'] for a in accounts), 2), 'as_of': oldest.isoformat(),
            'source': 'transactions', 'stale': (today - oldest).days > BALANCE_STALE_DAYS,
            'accounts': accounts}


def compute_cash_flow(*, today: date, month_rows: List[Dict], excluded_ids: Set[str],
                      income: Dict, subs: List[Dict], balance: Optional[Dict],
                      emergency_buffer: Optional[float]) -> Dict:
    """
    Remaining disposable income. Two bases:
      balance — known balance − bills due before next income − buffer
      income  — expected monthly income − fixed paid − fixed still due this
                month − variable spent − buffer
    Each rupee is counted once: card bill payments, savings transfers and
    duplicates are not spending; a paid bill is not also 'upcoming'.
    """
    from backend.services.subscription_killer import counts_as_commitment
    month_end = today.replace(day=monthrange(today.year, today.month)[1])
    next_income = _d(income.get('next_income_date'))

    commitments = [s for s in subs if counts_as_commitment(s)]
    spent_rows = [r for r in month_rows if counted_debit(r, excluded_ids)]
    fixed_rows = [r for r in spent_rows if any(_sub_matches(r, s) for s in commitments)]
    fixed_paid = round(sum(_amt(r) for r in fixed_rows), 2)
    total_spent = round(sum(_amt(r) for r in spent_rows), 2)
    variable_spent = round(total_spent - fixed_paid, 2)

    buffer = float(emergency_buffer) if emergency_buffer is not None else 0.0

    if balance is not None:
        basis = 'balance'
        period_end = next_income - timedelta(days=1) if next_income and (next_income - today).days <= INCOME_PERIOD_MAX_DAYS else month_end
        period_end = max(period_end, today)
        bills = upcoming_bills(subs, month_rows, today, period_end)
        upcoming_total = round(sum(b['amount'] for b in bills), 2)
        disposable = balance['amount'] - upcoming_total - buffer
    elif income.get('expected_amount'):
        basis = 'income'
        period_end = month_end
        bills = upcoming_bills(subs, month_rows, today, period_end)
        upcoming_total = round(sum(b['amount'] for b in bills), 2)
        disposable = float(income['expected_amount']) - fixed_paid - upcoming_total - variable_spent - buffer
    else:
        period_end = month_end
        bills = upcoming_bills(subs, month_rows, today, period_end)
        upcoming_total = round(sum(b['amount'] for b in bills), 2)
        return {
            'basis': None,
            'message': 'Add your monthly income or current balance to see how much you can safely spend.',
            'period_end': period_end.isoformat(), 'days_remaining': (period_end - today).days + 1,
            'income': income, 'fixed_paid': fixed_paid, 'fixed_upcoming': upcoming_total,
            'variable_spent': variable_spent, 'upcoming_bills': bills, 'balance': None,
            'emergency_buffer': buffer, 'buffer_configured': emergency_buffer is not None,
            'disposable': None, 'safe_daily': None, 'shortfall': None,
        }

    days_remaining = max(1, (period_end - today).days + 1)
    disposable = round(disposable, 2)
    return {
        'basis': basis,
        'period_end': period_end.isoformat(),
        'days_remaining': days_remaining,
        'income': income,
        'fixed_paid': fixed_paid,
        'fixed_upcoming': upcoming_total,
        'variable_spent': variable_spent,
        'upcoming_bills': bills,
        'balance': balance,
        'emergency_buffer': round(buffer, 2),
        'buffer_configured': emergency_buffer is not None,
        'disposable': max(0.0, disposable),
        'safe_daily': round(max(0.0, disposable) / days_remaining, 2),
        'shortfall': round(-disposable, 2) if disposable < 0 else 0.0,
    }


class BudgetCoach:
    """
    Core budget tracking and coaching logic.
    Calculates daily safe limits and status per category.
    """
    
    @staticmethod
    def get_current_month_year() -> tuple:
        """Get current month and year."""
        now = datetime.now()
        return now.month, now.year
    
    @staticmethod
    def get_days_in_month(month: int, year: int) -> int:
        """Get total days in given month."""
        return monthrange(year, month)[1]
    
    @staticmethod
    def calculate_progress(
        monthly_limit: float,
        spent: float,
        current_day: int,
        days_in_month: int
    ) -> Dict:
        """
        Calculate progress, daily safe limit, and status for a category.
        """
        if monthly_limit <= 0:
            return {
                "monthly_limit": monthly_limit,
                "spent": spent,
                "remaining": 0,
                "percentage_used": 0,
                "daily_ideal": 0,
                "daily_safe_limit": 0,
                "days_left": 0,
                "status": "no_budget",
                "status_emoji": "❓",
                "status_message": "No budget set",
            }
        
        # Pace calculations
        daily_ideal = monthly_limit / days_in_month
        expected_spent_by_now = daily_ideal * current_day
        percentage_used = (spent / monthly_limit) * 100
        expected_percentage = (current_day / days_in_month) * 100
        
        # Remaining
        remaining = max(0, monthly_limit - spent)
        days_left = max(1, days_in_month - current_day)
        daily_safe_limit = remaining / days_left
        
        # Status
        if spent >= monthly_limit:
            status = "over_budget"
            status_emoji = "🔴"
            status_message = "Over budget!"
        elif percentage_used > expected_percentage * 1.2:
            status = "warning"
            status_emoji = "🟡"
            status_message = "Spending fast"
        elif percentage_used > expected_percentage * 0.9:
            status = "on_track"
            status_emoji = "🟢"
            status_message = "On track"
        elif percentage_used < expected_percentage * 0.5:
            status = "under_spending"
            status_emoji = "💚"
            status_message = "Great pace!"
        else:
            status = "good"
            status_emoji = "🟢"
            status_message = "Good pace"
        
        return {
            "monthly_limit": round(monthly_limit, 2),
            "spent": round(spent, 2),
            "remaining": round(remaining, 2),
            "percentage_used": round(percentage_used, 1),
            "expected_percentage": round(expected_percentage, 1),
            "daily_ideal": round(daily_ideal, 2),
            "daily_safe_limit": round(daily_safe_limit, 2),
            "days_left": days_left,
            "status": status,
            "status_emoji": status_emoji,
            "status_message": status_message,
        }
    
    @staticmethod
    def get_user_budgets(user_id: str, month: int, year: int) -> List[Dict]:
        """Get all budgets for a user for given month."""
        try:
            response = supabase.table('budgets').select('*')\
                .eq('user_id', user_id)\
                .eq('month', month)\
                .eq('year', year)\
                .execute()
            return response.data
        except Exception as e:
            print(f"Error fetching budgets: {e}")
            return []
    
    @staticmethod
    def get_user_spending_by_category(
        user_id: str, 
        month: int, 
        year: int
    ) -> Dict[str, float]:
        """
        Get total spending per category for current month.
        Returns: {"food": 3200, "transport": 1500, ...}
        """
        try:
            rows = BudgetCoach._month_rows(user_id, month, year)
            return BudgetCoach._spending_from_rows(user_id, rows)
        except Exception as e:
            print(f"Error fetching spending: {e}")
            return {}

    MONTH_COLUMNS = ('id, raw_text, category, amount, direction, merchant_key, transaction_date, '
                     'account_masked, refund_of, is_refund, duplicate_of, review_status')
    MONTH_COLUMNS_LEGACY = 'id, raw_text, category, amount, direction, merchant_key, transaction_date'

    @staticmethod
    def _month_rows(user_id: str, month: int, year: int) -> List[Dict]:
        start_date = f"{year}-{month:02d}-01"
        end_date = f"{year}-{month:02d}-{BudgetCoach.get_days_in_month(month, year):02d}"

        def fetch(columns):
            rows, offset = [], 0
            while True:
                batch = (
                    supabase.table('raw_transactions').select(columns)
                    .eq('user_id', user_id)
                    .gte('transaction_date', start_date)
                    .lte('transaction_date', end_date)
                    .order('transaction_date')
                    .range(offset, offset + 999)
                    .execute().data or []
                )
                rows.extend(batch)
                if len(batch) < 1000:
                    return rows
                offset += 1000
        try:
            return fetch(BudgetCoach.MONTH_COLUMNS)
        except Exception:
            return fetch(BudgetCoach.MONTH_COLUMNS_LEGACY)  # migration 002 not applied

    @staticmethod
    def savings_transfer_ids(user_id: str) -> Set[str]:
        """Transactions reconciled as transfers into the user's own savings."""
        try:
            rows = supabase.table('savings_transfers').select('reconciled_transaction_id') \
                .eq('user_id', user_id).not_.is_('reconciled_transaction_id', 'null').execute().data or []
            return {r['reconciled_transaction_id'] for r in rows if r.get('reconciled_transaction_id')}
        except Exception:
            return set()

    @staticmethod
    def _spending_from_rows(user_id: str, rows: List[Dict], excluded: Optional[Set[str]] = None) -> Dict[str, float]:
        excluded = BudgetCoach.savings_transfer_ids(user_id) if excluded is None else excluded
        ids = {r.get('id') for r in rows}
        missing = list({r['refund_of'] for r in rows if r.get('refund_of') and r['refund_of'] not in ids})
        origin_categories = {}
        if missing:
            try:
                found = supabase.table('raw_transactions').select('id, category') \
                    .eq('user_id', user_id).in_('id', missing[:100]).execute().data or []
                origin_categories = {r['id']: r.get('category') for r in found}
            except Exception as e:
                print(f"Refund origin lookup failed: {e}")
        return aggregate_spending(rows, excluded, origin_categories)

    # --------------------------------------------------------
    # Cash flow (income, fixed vs variable, upcoming bills, balance, buffer)
    # --------------------------------------------------------
    @staticmethod
    def _profile(user_id: str) -> Dict:
        try:
            return supabase.table('user_profiles') \
                .select('monthly_income, pay_day, emergency_buffer, manual_balance, manual_balance_at') \
                .eq('id', user_id).maybe_single().execute().data or {}
        except Exception:
            try:
                return supabase.table('user_profiles').select('monthly_income') \
                    .eq('id', user_id).maybe_single().execute().data or {}
            except Exception as e:
                print(f"Profile lookup failed: {e}")
                return {}

    @staticmethod
    def get_available_balance(user_id: str, profile: Optional[Dict] = None,
                              today: Optional[date] = None) -> Optional[Dict]:
        """Best current balance estimate, or None when nothing supports one."""
        today = today or date.today()
        profile = BudgetCoach._profile(user_id) if profile is None else profile
        since = (today - timedelta(days=BALANCE_ACCOUNT_MAX_AGE_DAYS)).isoformat()
        balance_rows = []
        # created_at only breaks same-day ties and not every schema has it on
        # raw_transactions; without it, same-day order comes from the balances.
        for cols in ('account_masked, balance_after, amount, direction, transaction_date, transaction_time, created_at',
                     'account_masked, balance_after, amount, direction, transaction_date, transaction_time'):
            try:
                balance_rows = (
                    supabase.table('raw_transactions').select(cols)
                    .eq('user_id', user_id).gte('transaction_date', since)
                    .not_.is_('balance_after', 'null')
                    .order('transaction_date', desc=True).limit(200)
                    .execute().data or []
                )
                break
            except Exception:
                balance_rows = []  # column missing (or migration 002 not applied)
        mark_day_end_balances(balance_rows)
        anchors = [_d(r['transaction_date']) for r in balance_rows if _d(r.get('transaction_date'))]
        if _d(profile.get('manual_balance_at')):
            anchors.append(_d(profile['manual_balance_at']))
        if not anchors:
            return None
        try:
            later_rows = (
                supabase.table('raw_transactions')
                .select('amount, direction, account_masked, transaction_date')
                .eq('user_id', user_id).gt('transaction_date', min(anchors).isoformat())
                .execute().data or []
            )
        except Exception:
            later_rows = []
        return resolve_balance(balance_rows, later_rows, profile, today)

    @staticmethod
    def get_cash_flow(user_id: str, month_rows: Optional[List[Dict]] = None,
                      excluded: Optional[Set[str]] = None, today: Optional[date] = None) -> Dict:
        from backend.services.subscription_killer import SubscriptionKiller
        today = today or date.today()
        if month_rows is None:
            month_rows = BudgetCoach._month_rows(user_id, today.month, today.year)
        excluded = BudgetCoach.savings_transfer_ids(user_id) if excluded is None else excluded
        profile = BudgetCoach._profile(user_id)

        since = (today.replace(day=1) - relativedelta(months=INCOME_LOOKBACK_MONTHS)).isoformat()
        try:
            try:
                income_rows = supabase.table('raw_transactions') \
                    .select('amount, direction, category, merchant_key, transaction_date, is_refund') \
                    .eq('user_id', user_id).eq('direction', 'credit').gte('transaction_date', since) \
                    .execute().data or []
            except Exception:
                income_rows = supabase.table('raw_transactions') \
                    .select('amount, direction, category, merchant_key, transaction_date') \
                    .eq('user_id', user_id).eq('direction', 'credit').gte('transaction_date', since) \
                    .execute().data or []
        except Exception as e:
            print(f"Income history lookup failed: {e}")
            income_rows = []

        return compute_cash_flow(
            today=today,
            month_rows=month_rows,
            excluded_ids=excluded,
            income=detect_income(income_rows, profile, today),
            subs=SubscriptionKiller.get_user_subscriptions(user_id),
            balance=BudgetCoach.get_available_balance(user_id, profile, today),
            emergency_buffer=profile.get('emergency_buffer'),
        )

    @staticmethod
    def update_cash_flow_settings(user_id: str, fields: Dict) -> Dict:
        """fields: any of pay_day, emergency_buffer, manual_balance (None clears)."""
        update = {}
        for k in ('pay_day', 'emergency_buffer'):
            if k in fields:
                update[k] = fields[k]
        if 'manual_balance' in fields:
            update['manual_balance'] = fields['manual_balance']
            update['manual_balance_at'] = datetime.now().isoformat() if fields['manual_balance'] is not None else None
        if not update:
            return {'success': True, 'updated': []}
        try:
            supabase.table('user_profiles').update(update).eq('id', user_id).execute()
            return {'success': True, 'updated': sorted(update)}
        except Exception as e:
            msg = str(e)
            if 'column' in msg:
                return {'success': False, 'error': 'Run backend/migrations/002_feature_enhancements.sql first.'}
            return {'success': False, 'error': msg}
    
    @staticmethod
    def get_full_budget_status(user_id: str) -> Dict:
        """
        Returns complete budget status for current month.
        """
        month, year = BudgetCoach.get_current_month_year()
        days_in_month = BudgetCoach.get_days_in_month(month, year)
        current_day = datetime.now().day
        
        budgets = BudgetCoach.get_user_budgets(user_id, month, year)
        try:
            month_rows = BudgetCoach._month_rows(user_id, month, year)
        except Exception as e:
            print(f"Error fetching spending: {e}")
            month_rows = []
        excluded = BudgetCoach.savings_transfer_ids(user_id)
        spending = BudgetCoach._spending_from_rows(user_id, month_rows, excluded)

        # Cash flow is additive: a failure here never breaks the budget view.
        try:
            cash_flow = BudgetCoach.get_cash_flow(user_id, month_rows, excluded)
        except Exception as e:
            print(f"Cash flow failed: {e}")
            cash_flow = None

        if not budgets:
            return {
                "has_budget": False,
                "month": month,
                "year": year,
                "current_day": current_day,
                "days_in_month": days_in_month,
                "categories": [],
                "total": None,
                "message": "No budget set for this month",
                "cash_flow": cash_flow,
            }
        
        # Calculate per-category progress
        categories_data = []
        total_limit = 0
        total_spent = 0
        
        for budget in budgets:
            category = budget['category']
            limit = budget['monthly_limit']
            spent = spending.get(category, 0)
            
            progress = BudgetCoach.calculate_progress(
                monthly_limit=limit,
                spent=spent,
                current_day=current_day,
                days_in_month=days_in_month,
            )
            
            categories_data.append({
                "category": category,
                "is_ai_suggested": budget.get('is_ai_suggested', False),
                **progress,
            })
            
            total_limit += limit
            total_spent += spent
        
        # Overall total progress
        total_progress = BudgetCoach.calculate_progress(
            monthly_limit=total_limit,
            spent=total_spent,
            current_day=current_day,
            days_in_month=days_in_month,
        )
        
        return {
            "has_budget": True,
            "month": month,
            "year": year,
            "month_name": datetime(year, month, 1).strftime("%B"),
            "current_day": current_day,
            "days_in_month": days_in_month,
            "days_left": days_in_month - current_day,
            "categories": categories_data,
            "total": total_progress,
            "cash_flow": cash_flow,
        }
    
    @staticmethod
    def save_budgets(
        user_id: str,
        budgets_data: Dict[str, float],
        is_ai_suggested: bool = False,
    ) -> Dict:
        """
        Save or update budgets for current month.
        budgets_data format: {"food": 5000, "transport": 2500, ...}
        """
        month, year = BudgetCoach.get_current_month_year()
        saved_count = 0
        
        try:
            for category, limit in budgets_data.items():
                if limit <= 0:
                    continue
                
                # Upsert (insert or update)
                supabase.table('budgets').upsert({
                    'user_id': user_id,
                    'category': category.lower(),
                    'monthly_limit': float(limit),
                    'month': month,
                    'year': year,
                    'is_ai_suggested': is_ai_suggested,
                    'updated_at': datetime.now().isoformat(),
                }, on_conflict='user_id,category,month,year').execute()
                
                saved_count += 1
            
            return {
                "success": True,
                "saved": saved_count,
                "month": month,
                "year": year,
            }
        except Exception as e:
            return {
                "success": False,
                "error": str(e),
            }
    
    @staticmethod
    def delete_budget(user_id: str, category: str) -> bool:
        """Delete a specific category budget for current month."""
        month, year = BudgetCoach.get_current_month_year()
        try:
            supabase.table('budgets').delete()\
                .eq('user_id', user_id)\
                .eq('category', category.lower())\
                .eq('month', month)\
                .eq('year', year)\
                .execute()
            return True
        except Exception as e:
            print(f"Delete error: {e}")
            return False
