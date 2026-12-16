"""
Financial Anomaly Alerts — spots spending that is unusual FOR THIS USER.

Three detectors, each measured against the user's own history:
  large_transaction   much larger than the user's normal payments
                      (robust z-score on median/MAD + above k × their P95)
  unusual_for_merchant  much more than they usually pay this merchant
  category_spike      a category's month-to-date spend far above the same
                      point in previous months (pace-matched)

"Unusual" is not "fraud": alerts describe what is different, show the
evidence, carry a confidence score and can be marked "this was expected".
Ignored on purpose: committed bills / subscriptions (Subscription Killer
already watches their prices), card-bill payments, savings transfers,
refunds and unresolved duplicates (Budget Coach's counted_debit rules).
Not enough history -> no alert, never a guess.

Separate from the older demo model in ai_models/model_training/anomaly_detector.py
(a global IsolationForest on fixed sample amounts), which is left unchanged.
"""

from datetime import date, timedelta
from statistics import median
from typing import Dict, Iterable, List, Optional, Set

from backend.services.intelligence_common import (
    AlertStore, MIGRATION_HINT, NON_SPEND_CATEGORIES, SchemaMissing, amt, category_pace, db, fmt_inr,
    is_schema_missing, load_profile, load_transactions, month_key, now_iso, percentile, to_date,
)

HISTORY_DAYS = 180
SCAN_DAYS = 35
MIN_HISTORY_TXNS = 20
MIN_MERCHANT_TXNS = 3
MIN_CATEGORY_MONTHS = 2
MIN_DAY_FOR_CATEGORY = 3
PERSIST_CONFIDENCE = 0.5
# A big payment that matches what the user regularly pays this payee (rent to
# a landlord, an EMI, school fees) is their normal, not "larger than usual".
REGULAR_PAYEE_TXNS = 2
REGULAR_PAYEE_RATIO = 1.3

SENSITIVITY = {
    #          robust z, × P95, × merchant median, × usual category pace, min ₹ difference
    'low':    {'z': 6.0, 'k': 2.0, 'merchant': 3.5, 'category': 2.0, 'category_min': 2000},
    'normal': {'z': 4.0, 'k': 1.5, 'merchant': 2.5, 'category': 1.5, 'category_min': 1000},
    'high':   {'z': 3.0, 'k': 1.2, 'merchant': 2.0, 'category': 1.3, 'category_min': 500},
}
DEFAULT_MIN_AMOUNT = 1000.0
ALERT_TYPES = ('large_transaction', 'unusual_for_merchant', 'category_spike')

DEFAULT_PREFERENCES = {'sensitivity': 'normal', 'min_amount': DEFAULT_MIN_AMOUNT, 'muted_types': [],
                       'muted_categories': [], 'expected_merchants': []}


def normalize_preferences(raw: Optional[Dict]) -> Dict:
    p = {**DEFAULT_PREFERENCES, **{k: v for k, v in (raw or {}).items() if v is not None}}
    if p['sensitivity'] not in SENSITIVITY:
        p['sensitivity'] = 'normal'
    try:
        p['min_amount'] = max(0.0, float(p['min_amount']))
    except (TypeError, ValueError):
        p['min_amount'] = DEFAULT_MIN_AMOUNT
    for k in ('muted_types', 'muted_categories', 'expected_merchants'):
        p[k] = sorted({str(x) for x in (p.get(k) or [])})
    return p


def _clip01(x: float) -> float:
    return max(0.0, min(1.0, x))


def _label(row: Dict) -> str:
    return (row.get('raw_text') or row.get('merchant_key') or 'this payee').strip().title()


# ------------------------------------------------------------
# Pure detection
# ------------------------------------------------------------

def eligible_debits(rows: List[Dict], excluded_ids: Set[str], subs: List[Dict], prefs: Dict) -> List[Dict]:
    """Debits that are real, discretionary spending the user hasn't told us to ignore."""
    from backend.services.budget_coach import counted_debit, _sub_matches
    from backend.services.subscription_killer import counts_as_commitment

    commitments = [s for s in subs if counts_as_commitment(s)]
    muted = set(prefs['muted_categories'])
    out = []
    for r in rows:
        if not counted_debit(r, excluded_ids) or not to_date(r.get('transaction_date')):
            continue
        if (r.get('category') or 'other') in muted:
            continue
        if any(_sub_matches(r, s) for s in commitments):
            continue
        out.append(r)
    return out


def detect_transaction_anomalies(debits: List[Dict], targets: Iterable[Dict], prefs: Dict) -> List[Dict]:
    """At most one alert per transaction: 'large' wins over 'unusual for merchant'."""
    t = SENSITIVITY[prefs['sensitivity']]
    min_amount = prefs['min_amount']
    expected = set(prefs['expected_merchants'])
    muted_types = set(prefs['muted_types'])
    alerts = []
    for tx in targets:
        x = amt(tx)
        tdate = to_date(tx.get('transaction_date'))
        if x < min_amount or not tdate or not tx.get('id'):
            continue
        window = tdate - timedelta(days=HISTORY_DAYS)
        prior = [r for r in debits if r.get('id') != tx['id']
                 and window <= to_date(r['transaction_date']) <= tdate]
        alert = None

        # 1) large compared with all the user's payments
        if 'large_transaction' not in muted_types and len(prior) >= MIN_HISTORY_TXNS:
            values = [amt(r) for r in prior]
            med = median(values)
            mad = median(abs(v - med) for v in values)
            scale = max(1.4826 * mad, 0.1 * med, 1.0)
            z = (x - med) / scale
            p95 = percentile(values, 95) or 0.0
            key0 = tx.get('merchant_key')
            payee = [amt(r) for r in prior if key0 and r.get('merchant_key') == key0]
            regular = len(payee) >= REGULAR_PAYEE_TXNS and x <= REGULAR_PAYEE_RATIO * median(payee)
            if z >= t['z'] and x >= t['k'] * p95 and not regular:
                multiple = x / med if med > 0 else None
                over = x / (t['k'] * p95) if p95 > 0 else 2.0
                conf = 0.5 + 0.25 * _clip01((len(prior) - MIN_HISTORY_TXNS) / 40) + 0.25 * _clip01(over - 1)
                severity = 'high' if p95 and x >= 3 * p95 else 'medium' if p95 and x >= 2 * p95 else 'low'
                alert = {
                    'type': 'large_transaction', 'severity': severity, 'confidence': round(conf, 2),
                    'title': f"Larger than usual: {fmt_inr(x)} at {_label(tx)}",
                    'message': (f"This is bigger than {('about ' + f'{multiple:.1f}× ') if multiple else ''}"
                                f"your typical payment of {fmt_inr(med)}"
                                f" and above 95% of your payments in the last {HISTORY_DAYS} days. "
                                "If you recognise it, mark it as expected."),
                    'evidence': {'amount': round(x, 2), 'typical_amount': round(med, 2),
                                 'p95_amount': round(p95, 2), 'multiple': round(multiple, 2) if multiple else None,
                                 'robust_z': round(z, 2), 'history_count': len(prior)},
                }

        # 2) unusual for this merchant (only if not already flagged as large)
        key = tx.get('merchant_key')
        if (alert is None and key and key not in expected
                and 'unusual_for_merchant' not in muted_types):
            same = [amt(r) for r in prior if r.get('merchant_key') == key]
            if len(same) >= MIN_MERCHANT_TXNS:
                med_m = median(same)
                if med_m > 0 and x >= t['merchant'] * med_m:
                    multiple = x / med_m
                    conf = (0.5 + 0.25 * _clip01((len(same) - MIN_MERCHANT_TXNS) / 7)
                            + 0.25 * _clip01(multiple / t['merchant'] - 1))
                    if (tx.get('merchant_confidence') is not None and tx['merchant_confidence'] < 0.6):
                        conf *= 0.8  # merchant identity is uncertain
                    alert = {
                        'type': 'unusual_for_merchant',
                        'severity': 'medium' if multiple >= 2 * t['merchant'] else 'low',
                        'confidence': round(conf, 2),
                        'title': f"Higher than usual at {_label(tx)}: {fmt_inr(x)}",
                        'message': (f"You usually pay about {fmt_inr(med_m)} here; this is "
                                    f"{multiple:.1f}× that."),
                        'evidence': {'amount': round(x, 2), 'merchant_typical': round(med_m, 2),
                                     'multiple': round(multiple, 2), 'merchant_count': len(same)},
                    }
        if alert is None or (key and key in expected and alert['type'] == 'large_transaction'
                             and alert['severity'] != 'high'):
            continue
        alert['evidence'].update({'merchant_key': key, 'merchant': _label(tx),
                                  'category': tx.get('category'), 'date': tdate.isoformat()})
        alerts.append({**alert, 'kind': 'anomaly', 'transaction_id': tx['id'],
                       'period_key': month_key(tdate), 'dedupe_key': f"anomaly:txn:{tx['id']}"})
    return alerts


def detect_category_spikes(rows: List[Dict], excluded_ids: Set[str], prefs: Dict, today: date) -> List[Dict]:
    """Category month-to-date spend vs the same days of the previous 3 months."""
    if 'category_spike' in set(prefs['muted_types']) or today.day < MIN_DAY_FOR_CATEGORY:
        return []
    t = SENSITIVITY[prefs['sensitivity']]
    # one-off big purchases get their own large-transaction alert, not a category surge
    pace = category_pace(rows, excluded_ids, today, drop_one_offs=True)
    months = pace['months_with_data']
    if months < MIN_CATEGORY_MONTHS:
        return []
    muted = set(prefs['muted_categories'])
    alerts = []
    for cat, p in pace['categories'].items():
        if cat in NON_SPEND_CATEGORIES or cat in muted or p['usual_same_day'] is None:
            continue
        mtd, usual = p['mtd'], p['usual_same_day']
        diff = mtd - usual
        if diff < t['category_min']:
            continue
        if usual > 0:
            ratio = mtd / usual
            if ratio < t['category']:
                continue
            conf = 0.5 + 0.2 * _clip01((months - 2) / 1) + 0.3 * _clip01(ratio / t['category'] - 1)
            severity = ('high' if ratio >= 3 and diff >= 5 * t['category_min']
                        else 'medium' if ratio >= 2 else 'low')
            vs = f"about {fmt_inr(usual)} by this point in a typical month ({ratio:.1f}×)"
        else:
            if mtd < 3 * t['category_min']:
                continue
            ratio, conf, severity = None, 0.55, 'low'
            vs = "almost nothing by this point in recent months"
        alerts.append({
            'kind': 'anomaly', 'type': 'category_spike', 'severity': severity, 'confidence': round(conf, 2),
            'title': f"{cat.title()} spending is up this month",
            'message': f"{fmt_inr(mtd)} so far this month vs {vs}.",
            'evidence': {'category': cat, 'month_to_date': mtd, 'usual_same_day': usual,
                         'usual_full_month': p['usual_full_month'], 'ratio': round(ratio, 2) if ratio else None,
                         'months_compared': months, 'day_of_month': today.day},
            'transaction_id': None, 'period_key': month_key(today),
            'dedupe_key': f"anomaly:category:{cat}:{month_key(today)}",
        })
    return alerts


def detect_all(rows: List[Dict], excluded_ids: Set[str], subs: List[Dict], prefs: Dict, today: date,
               transaction_ids: Optional[Set[str]] = None) -> Dict:
    """Pure entry point: {'alerts': persistable, 'informational': low-confidence}."""
    prefs = normalize_preferences(prefs)
    debits = eligible_debits(rows, excluded_ids, subs, prefs)
    # Only recent payments are worth an alert: importing an old statement
    # must not raise a wave of alerts about months-old spending.
    since = today - timedelta(days=SCAN_DAYS)
    targets = [r for r in debits if since <= to_date(r['transaction_date']) <= today
               and (transaction_ids is None or r.get('id') in transaction_ids)]
    found = detect_transaction_anomalies(debits, targets, prefs) + \
        detect_category_spikes(rows, excluded_ids, prefs, today)
    return {'alerts': [a for a in found if a['confidence'] >= PERSIST_CONFIDENCE],
            'informational': [a for a in found if a['confidence'] < PERSIST_CONFIDENCE]}


# ------------------------------------------------------------
# I/O shell
# ------------------------------------------------------------

class AlertNotFound(Exception):
    pass


class FinancialAlerts:
    """Scanning plus the alert inbox (shared by anomalies, cash-flow and insights)."""

    @staticmethod
    def preferences(user_id: str) -> Dict:
        return normalize_preferences(load_profile(user_id).get('alert_preferences'))

    @staticmethod
    def update_preferences(user_id: str, changes: Dict) -> Dict:
        prefs = normalize_preferences({**FinancialAlerts.preferences(user_id),
                                       **{k: v for k, v in changes.items() if k in DEFAULT_PREFERENCES}})
        try:
            db().table('user_profiles').update({'alert_preferences': prefs}).eq('id', user_id).execute()
        except Exception as e:
            if is_schema_missing(e):
                raise SchemaMissing(MIGRATION_HINT) from e
            raise
        return prefs

    @staticmethod
    def scan(user_id: str, today: Optional[date] = None, transaction_ids: Optional[Iterable[str]] = None) -> Dict:
        from backend.services.budget_coach import BudgetCoach
        from backend.services.subscription_killer import SubscriptionKiller
        today = today or date.today()
        rows = load_transactions(user_id, min(today - timedelta(days=HISTORY_DAYS + SCAN_DAYS),
                                              today.replace(day=1) - timedelta(days=100)))
        rows = [r for r in rows if (to_date(r.get('transaction_date')) or today) <= today]
        ids = set(transaction_ids) if transaction_ids is not None else None
        result = detect_all(rows, BudgetCoach.savings_transfer_ids(user_id),
                            SubscriptionKiller.get_user_subscriptions(user_id),
                            FinancialAlerts.preferences(user_id), today, ids)
        stats = AlertStore.upsert(user_id, result['alerts'])
        return {**stats, 'found': len(result['alerts']), 'informational': len(result['informational'])}

    @staticmethod
    def list_alerts(user_id: str, status: Optional[str] = None, kind: Optional[str] = None,
                    limit: int = 50) -> List[Dict]:
        try:
            q = db().table('financial_alerts').select('*').eq('user_id', user_id)
            if status == 'active':
                q = q.in_('status', ['new', 'seen'])
            elif status:
                q = q.eq('status', status)
            if kind:
                q = q.eq('kind', kind)
            return q.order('created_at', desc=True).limit(limit).execute().data or []
        except Exception as e:
            if is_schema_missing(e):
                raise SchemaMissing(MIGRATION_HINT) from e
            raise

    @staticmethod
    def unread_count(user_id: str) -> Dict:
        rows = FinancialAlerts.list_alerts(user_id, status='new', limit=500)
        by = {'high': 0, 'medium': 0, 'low': 0}
        for r in rows:
            by[r.get('severity') or 'low'] = by.get(r.get('severity') or 'low', 0) + 1
        return {'unread': len(rows), 'by_severity': by}

    @staticmethod
    def _owned(user_id: str, alert_id: str) -> Dict:
        try:
            rows = db().table('financial_alerts').select('*').eq('id', alert_id).eq('user_id', user_id) \
                .execute().data or []
        except Exception as e:
            if is_schema_missing(e):
                raise SchemaMissing(MIGRATION_HINT) from e
            rows = []
        if not rows:
            raise AlertNotFound(alert_id)
        return rows[0]

    @staticmethod
    def set_status(user_id: str, alert_id: str, status: str) -> Dict:
        alert = FinancialAlerts._owned(user_id, alert_id)
        if status == 'seen' and alert['status'] != 'new':
            return alert  # never "un-dismiss" by viewing
        update = {'status': status, 'updated_at': now_iso()}
        if status == 'seen':
            update['seen_at'] = now_iso()
        db().table('financial_alerts').update(update).eq('id', alert_id).eq('user_id', user_id).execute()
        if status == 'expected':
            key = (alert.get('evidence') or {}).get('merchant_key')
            if key:
                prefs = FinancialAlerts.preferences(user_id)
                if key not in prefs['expected_merchants']:
                    try:
                        FinancialAlerts.update_preferences(
                            user_id, {'expected_merchants': prefs['expected_merchants'] + [key]})
                    except Exception as e:
                        print(f"Expected-merchant preference not saved: {e}")
        return {**alert, **update}

    @staticmethod
    def mark_all_seen(user_id: str) -> int:
        rows = FinancialAlerts.list_alerts(user_id, status='new', limit=500)
        if rows:
            db().table('financial_alerts').update({'status': 'seen', 'seen_at': now_iso(), 'updated_at': now_iso()}) \
                .eq('user_id', user_id).eq('status', 'new').execute()
        return len(rows)
