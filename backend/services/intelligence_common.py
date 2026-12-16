"""
Shared building blocks for the intelligence features (cash-flow forecast,
goals planner, anomaly alerts, financial agent).

Pure helpers (dates, money, percentiles, same-day-of-month pace) plus two
thin I/O helpers: a paged, user-scoped transaction loader and AlertStore,
the single place alerts are written so the same finding is stored once.
"""

import os
import sys
from calendar import monthrange
from datetime import date, datetime, timezone
from decimal import Decimal, ROUND_HALF_UP, InvalidOperation
from statistics import median
from typing import Dict, Iterable, List, Optional, Set

from dateutil.relativedelta import relativedelta

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)
DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

import db_client  # noqa: E402  (module, so tests can swap db_client.supabase)

MIGRATION_HINT = "Run backend/migrations/003_intelligence_features.sql in the Supabase SQL editor."

# Columns the engines read. The legacy set works before migration 002.
TXN_COLUMNS = ('id, raw_text, category, amount, direction, merchant_key, transaction_date, '
               'account_masked, refund_of, is_refund, duplicate_of, review_status, merchant_confidence')
TXN_COLUMNS_LEGACY = 'id, raw_text, category, amount, direction, merchant_key, transaction_date'

# Categories where spending is a choice (used for cut suggestions / insights).
DISCRETIONARY = ('shopping', 'food', 'entertainment', 'travel')
# Never treated as "spending categories" for spikes or cuts.
NON_SPEND_CATEGORIES = {'income', 'transfers'}

SEVERITY_RANK = {'low': 0, 'medium': 1, 'high': 2}


class SchemaMissing(Exception):
    """Migration 003 has not been applied."""


def db():
    return db_client.supabase


def is_schema_missing(exc: Exception) -> bool:
    msg = str(exc).lower()
    return any(s in msg for s in ('does not exist', 'could not find', 'pgrst205', '42p01', '42703',
                                  'schema cache'))


# ------------------------------------------------------------
# Pure helpers
# ------------------------------------------------------------

def to_date(v) -> Optional[date]:
    if isinstance(v, datetime):
        return v.date()
    if isinstance(v, date):
        return v
    try:
        return date.fromisoformat(str(v)[:10])
    except (TypeError, ValueError):
        return None


def dec(v) -> Decimal:
    """Exact decimal from a DB/JSON number; bad input counts as 0."""
    if isinstance(v, Decimal):
        return v
    try:
        return Decimal(str(v)) if v is not None else Decimal('0')
    except (InvalidOperation, ValueError):
        return Decimal('0')


def money(v) -> float:
    """Decimal/float -> 2-dp float for responses (half-up, like a bank)."""
    return float(dec(v).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP))


def amt(row: Dict) -> float:
    try:
        return float(row.get('amount') or 0)
    except (TypeError, ValueError):
        return 0.0


def percentile(values: List[float], p: float) -> Optional[float]:
    """Linear-interpolated percentile (p in 0..100); None for no data."""
    if not values:
        return None
    s = sorted(values)
    if len(s) == 1:
        return float(s[0])
    k = (len(s) - 1) * p / 100.0
    lo = int(k)
    hi = min(lo + 1, len(s) - 1)
    return float(s[lo] + (s[hi] - s[lo]) * (k - lo))


def clamp_day(year: int, month: int, day: int) -> date:
    return date(year, month, min(day, monthrange(year, month)[1]))


def add_months(d: date, months: int, day: Optional[int] = None) -> date:
    """d + n months, keeping `day` (or d.day) and clamping to month end (31 -> 28/29/30)."""
    base = d.replace(day=1) + relativedelta(months=months)
    return clamp_day(base.year, base.month, day or d.day)


def month_key(d: date) -> str:
    return d.strftime('%Y-%m')


def fmt_inr(v) -> str:
    """₹ with Indian digit grouping: 100000 -> ₹1,00,000; keeps paise only when present."""
    q = dec(v).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)
    neg = q < 0
    q = abs(q)
    whole = int(q)
    paise = int((q - whole) * 100)
    s = str(whole)
    if len(s) > 3:
        head, tail = s[:-3], s[-3:]
        groups = []
        while len(head) > 2:
            groups.insert(0, head[-2:])
            head = head[:-2]
        if head:
            groups.insert(0, head)
        s = ','.join(groups) + ',' + tail
    out = f"₹{s}" + (f".{paise:02d}" if paise else '')
    return f"-{out}" if neg else out


def is_income_credit(row: Dict) -> bool:
    return (row.get('direction') == 'credit' and not row.get('is_refund')
            and (row.get('category') == 'income' or row.get('merchant_key') == 'salary'))


def category_pace(rows: List[Dict], excluded_ids: Set[str], today: date, months: int = 3,
                  drop_one_offs: bool = False) -> Dict:
    """
    Month-to-date spend per category vs the same days of the previous months.

    Comparing day 1..N of this month with day 1..N of earlier months avoids
    the false "you've spent more than usual" early in a month and the false
    "you've spent less" late in it. A prior month only counts when the user
    has any transaction in it (otherwise "no data" would look like "₹0").

    drop_one_offs: leave out of this month's figure any single payment larger
    than a whole usual month in its category (e.g. a laptop in 'shopping').
    That is a one-off, not a spending pace, so it must not drive "cut X a
    month" advice or a category-surge alert (it gets its own alert).

    Returns {'months_with_data': n, 'categories': {cat: {...}}, 'total': {...}}.
    """
    from backend.services.budget_coach import counted_debit

    month_start = today.replace(day=1)
    data_months = {month_key(d) for d in (to_date(r.get('transaction_date')) for r in rows) if d}
    prior = []
    for i in range(1, months + 1):
        m_start = month_start - relativedelta(months=i)
        if month_key(m_start) in data_months:
            m_days = monthrange(m_start.year, m_start.month)[1]
            prior.append((m_start, m_start.replace(day=min(today.day, m_days)),
                          m_start.replace(day=m_days)))

    def spend_between(start: date, end: date) -> Dict[str, float]:
        out: Dict[str, float] = {}
        for r in rows:
            d = to_date(r.get('transaction_date'))
            if not d or d < start or d > end or not counted_debit(r, excluded_ids):
                continue
            cat = r.get('category') or 'other'
            out[cat] = out.get(cat, 0.0) + amt(r)
        return out

    same_day = [spend_between(s, e) for s, e, _ in prior]
    full = [spend_between(s, f) for s, _, f in prior]
    usual_full = {c: median([m.get(c, 0.0) for m in full]) for m0 in full for c in m0} if full else {}

    current: Dict[str, float] = {}
    one_offs: Dict[str, List[Dict]] = {}
    for r in rows:
        d = to_date(r.get('transaction_date'))
        if not d or d < month_start or d > today or not counted_debit(r, excluded_ids):
            continue
        cat = r.get('category') or 'other'
        x = amt(r)
        if drop_one_offs and len(prior) >= 2 and usual_full.get(cat, 0) > 0 and x > usual_full[cat]:
            one_offs.setdefault(cat, []).append({'id': r.get('id'), 'amount': round(x, 2),
                                                 'date': d.isoformat()})
            continue
        current[cat] = current.get(cat, 0.0) + x
    cats = set(current) | set(one_offs) | {c for m in same_day for c in m}

    result = {}
    for c in cats:
        result[c] = {
            'mtd': round(current.get(c, 0.0), 2),
            'usual_same_day': round(median([m.get(c, 0.0) for m in same_day]), 2) if same_day else None,
            'usual_full_month': round(usual_full[c], 2) if c in usual_full else (0.0 if full else None),
            'one_offs': one_offs.get(c, []),
        }
    total_mtd = sum(v for c, v in current.items() if c not in NON_SPEND_CATEGORIES)
    total_same = [sum(v for c, v in m.items() if c not in NON_SPEND_CATEGORIES) for m in same_day]
    return {
        'months_with_data': len(prior),
        'day_of_month': today.day,
        'categories': result,
        'total': {'mtd': round(total_mtd, 2),
                  'usual_same_day': round(median(total_same), 2) if total_same else None},
    }


# ------------------------------------------------------------
# I/O helpers
# ------------------------------------------------------------

def load_transactions(user_id: str, since: date, until: Optional[date] = None) -> List[Dict]:
    """The user's transactions dated >= since (and <= until), paged past PostgREST's 1000-row cap."""
    def fetch(columns):
        rows, offset = [], 0
        while True:
            q = db().table('raw_transactions').select(columns) \
                .eq('user_id', user_id).gte('transaction_date', since.isoformat())
            if until:
                q = q.lte('transaction_date', until.isoformat())
            batch = q.order('transaction_date').range(offset, offset + 999).execute().data or []
            rows.extend(batch)
            if len(batch) < 1000:
                return rows
            offset += 1000
    try:
        return fetch(TXN_COLUMNS)
    except Exception:
        return fetch(TXN_COLUMNS_LEGACY)  # migration 002 not applied


def load_profile(user_id: str) -> Dict:
    for cols in ('monthly_income, pay_day, emergency_buffer, manual_balance, manual_balance_at, alert_preferences',
                 'monthly_income, pay_day, emergency_buffer, manual_balance, manual_balance_at',
                 'monthly_income'):
        try:
            resp = db().table('user_profiles').select(cols).eq('id', user_id).maybe_single().execute()
            return (resp.data if resp else None) or {}
        except Exception:
            continue
    return {}


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


class AlertStore:
    """
    The only writer of financial_alerts. A finding is identified by
    (user_id, dedupe_key):
      * new key            -> inserted (status 'new')
      * existing, dismissed or marked expected -> left alone, never resurrected
      * existing, severity went up -> updated in place and shown as new again
      * existing, otherwise -> figures refreshed in place, status kept
    """

    FIELDS = ('kind', 'type', 'severity', 'confidence', 'title', 'message', 'evidence',
              'transaction_id', 'period_key')

    @staticmethod
    def existing(user_id: str, keys: Iterable[str]) -> Dict[str, Dict]:
        keys = list(dict.fromkeys(keys))
        out: Dict[str, Dict] = {}
        for i in range(0, len(keys), 100):
            try:
                rows = db().table('financial_alerts').select('*').eq('user_id', user_id) \
                    .in_('dedupe_key', keys[i:i + 100]).execute().data or []
            except Exception as e:
                if is_schema_missing(e):
                    raise SchemaMissing(MIGRATION_HINT) from e
                raise
            out.update({r['dedupe_key']: r for r in rows})
        return out

    @staticmethod
    def upsert(user_id: str, alerts: List[Dict]) -> Dict:
        stats = {'created': 0, 'updated': 0, 'unchanged': 0, 'suppressed': 0}
        if not alerts:
            return stats
        current = AlertStore.existing(user_id, [a['dedupe_key'] for a in alerts])
        for a in alerts:
            row = {k: a.get(k) for k in AlertStore.FIELDS}
            old = current.get(a['dedupe_key'])
            if old is None:
                payload = {**row, 'user_id': user_id, 'dedupe_key': a['dedupe_key'], 'status': 'new'}
                # ignore_duplicates: a concurrent scan that inserted first wins, no error, no duplicate
                db().table('financial_alerts').upsert(
                    payload, on_conflict='user_id,dedupe_key', ignore_duplicates=True).execute()
                stats['created'] += 1
                continue
            if old.get('status') in ('dismissed', 'expected'):
                stats['suppressed'] += 1
                continue
            escalated = SEVERITY_RANK.get(row['severity'], 0) > SEVERITY_RANK.get(old.get('severity'), 0)
            changed = escalated or old.get('message') != row['message'] or old.get('evidence') != row['evidence']
            if not changed:
                stats['unchanged'] += 1
                continue
            update = {**row, 'updated_at': now_iso()}
            if escalated:
                update.update(status='new', seen_at=None)
            if old.get('message') != row['message']:
                update['narrative'] = None  # cached wording described old figures
            db().table('financial_alerts').update(update) \
                .eq('id', old['id']).eq('user_id', user_id).execute()
            stats['updated'] += 1
        return stats
