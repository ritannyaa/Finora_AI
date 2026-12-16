"""
Subscription Killer Service
Detects recurring payments (subscriptions and bills) from transactions,
tracks their health (price changes, trials, missed / failed payments) and
lets the user confirm or dismiss each detection. AI verdicts live in the route.

What makes something a subscription is not "the same merchant twice" — it is
a known merchant identity, charged a (near-)fixed amount on a regular cadence.
Each detection carries a confidence score; low-confidence ones are shown as
"needs confirmation" and are not counted as commitments until confirmed.
"""

import os
import re
import sys
from datetime import date, datetime, timedelta
from statistics import median
from typing import Dict, List, Optional, Tuple

from dateutil.relativedelta import relativedelta

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase


# ------------------------------------------------------------
# Cadence model
# ------------------------------------------------------------

# Allowed gap (days) per billing interval, and the grace period after the
# expected date before a payment counts as missed.
INTERVALS = {
    'weekly': {'window': (6, 8), 'step': relativedelta(weeks=1), 'grace': 3, 'per_month': 52 / 12},
    'monthly': {'window': (26, 35), 'step': relativedelta(months=1), 'grace': 7, 'per_month': 1.0},
    'quarterly': {'window': (84, 98), 'step': relativedelta(months=3), 'grace': 14, 'per_month': 1 / 3},
    'yearly': {'window': (350, 380), 'step': relativedelta(years=1), 'grace': 30, 'per_month': 1 / 12},
}

MIN_FIT_RATIO = 0.7          # share of gaps that must match the interval
STABLE_SPREAD = 0.15         # whole-series amount spread still treated as a fixed fee
STEP_SPREAD = 0.03           # spread allowed within each side of a price change
PRICE_CHANGE_MIN = 0.05      # >= 5% difference counts as a price change
TRIAL_MAX_AMOUNT = 5.0       # ₹1 / ₹2 mandate-verification style charges
TRIAL_MAX_RATIO = 0.10       # or <= 10% of the regular charge
COUNTS_AS_COMMITMENT = 0.7   # confidence needed to count without user confirmation
UPCOMING_ALERT_DAYS = 3
PRICE_ALERT_DAYS = 60
TRIAL_CONVERTED_ALERT_DAYS = 30

LEGACY_FIELDS = (
    'user_id', 'merchant', 'estimated_amount', 'occurrences', 'interval_type',
    'first_seen', 'last_seen', 'next_expected_date', 'updated_at',
)


def _d(value) -> Optional[date]:
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    try:
        return date.fromisoformat(str(value)[:10])
    except (TypeError, ValueError):
        return None


def _spread(values: List[float]) -> float:
    m = median(values)
    return (max(values) - min(values)) / m if m > 0 else float('inf')


def _classify_gap(g: float) -> Optional[str]:
    for name, spec in INTERVALS.items():
        lo, hi = spec['window']
        if lo <= g <= hi:
            return name
    return None


def _fits(gap: int, interval: str) -> bool:
    """A gap fits the interval directly or as one skipped cycle (2x)."""
    lo, hi = INTERVALS[interval]['window']
    return lo <= gap <= hi or 2 * lo <= gap <= 2 * hi


def monthly_equivalent(amount: float, interval_type: Optional[str]) -> float:
    """Normalize a charge to a per-month figure (weekly x 52/12, quarterly / 3 ...)."""
    spec = INTERVALS.get(interval_type or 'monthly')
    return (amount or 0) * (spec['per_month'] if spec else 1.0)


def next_date(last: date, interval_type: str) -> Optional[date]:
    spec = INTERVALS.get(interval_type)
    return last + spec['step'] if spec else None


def analyze_series(dates: List, amounts: List[float], today: Optional[date] = None) -> Optional[Dict]:
    """
    Pure analysis of one merchant's charges (any order). Returns None when
    there is nothing to analyze, otherwise a dict with:
      regular, interval_type, fit_ratio, cycles, amount_stable,
      estimated_amount, previous_amount, price_changed_at,
      trial_started_at, trial_converted_at, is_trial,
      first_seen, last_seen, next_expected_date, payment_status
    """
    today = today or date.today()
    pairs = sorted(
        ((_d(d), float(a)) for d, a in zip(dates, amounts) if _d(d) and a and float(a) > 0),
        key=lambda p: p[0],
    )
    if not pairs:
        return None

    out = {
        'first_seen': pairs[0][0], 'last_seen': pairs[-1][0],
        'trial_started_at': None, 'trial_converted_at': None, 'is_trial': False,
        'previous_amount': None, 'price_changed_at': None,
    }

    # Free trial / ₹1 verification charge followed by the real fee
    if len(pairs) >= 2:
        rest = [a for _, a in pairs[1:]]
        first_amt = pairs[0][1]
        if first_amt < median(rest) and (first_amt <= TRIAL_MAX_AMOUNT or first_amt <= TRIAL_MAX_RATIO * median(rest)):
            out['trial_started_at'], out['trial_converted_at'] = pairs[0][0], pairs[1][0]
            pairs = pairs[1:]
    elif pairs[0][1] <= TRIAL_MAX_AMOUNT:
        out['is_trial'] = True
        out['trial_started_at'] = pairs[0][0]

    series_dates = [d for d, _ in pairs]
    series_amts = [a for _, a in pairs]
    out['cycles'] = len(pairs)

    # Amounts: one stable fee, or one step change (a price change), or varying
    out['amount_stable'] = _spread(series_amts) <= STABLE_SPREAD
    out['estimated_amount'] = round(median(series_amts[-3:]), 2)
    for k in range(len(series_amts) - 1, 0, -1):
        left, right = series_amts[:k], series_amts[k:]
        if _spread(left) <= STEP_SPREAD and _spread(right) <= STEP_SPREAD:
            change = (median(right) - median(left)) / median(left)
            if abs(change) >= PRICE_CHANGE_MIN:
                out['previous_amount'] = round(median(left), 2)
                out['price_changed_at'] = series_dates[k]
                out['estimated_amount'] = round(median(right), 2)
                out['amount_stable'] = True
            break

    # Cadence
    if len(pairs) < 2:
        out.update({'regular': None, 'interval_type': None, 'fit_ratio': 0.0,
                    'next_expected_date': None,
                    'payment_status': 'trial' if out['is_trial'] else 'ok'})
        return out

    gaps = [(series_dates[i + 1] - series_dates[i]).days for i in range(len(series_dates) - 1)]
    direct = [g for g in gaps if _classify_gap(g)]
    interval = _classify_gap(median(direct)) if direct else None
    fit_ratio = (sum(1 for g in gaps if _fits(g, interval)) / len(gaps)) if interval else 0.0
    regular = bool(interval) and fit_ratio >= MIN_FIT_RATIO
    out.update({'regular': regular, 'interval_type': interval if regular else 'irregular',
                'fit_ratio': round(fit_ratio, 2)})

    if not regular:
        out.update({'next_expected_date': None, 'payment_status': 'ok'})
        return out

    nxt = next_date(series_dates[-1], interval)
    status = 'ok'
    if nxt and today > nxt + timedelta(days=INTERVALS[interval]['grace']):
        status = 'missed'
    out.update({'next_expected_date': nxt, 'payment_status': status})
    return out


def compute_confidence(*, known_service: bool, merchant_confidence: float, cycles: int,
                       amount_stable: bool, fit_ratio: float, confident_bill: bool) -> float:
    score = 0.0
    if known_service:
        score += 0.35
    if confident_bill:
        score += 0.2
    if merchant_confidence >= 0.8:
        score += 0.15
    if cycles >= 3:
        score += 0.3
    elif cycles == 2:
        score += 0.15
    if amount_stable:
        score += 0.1
    if fit_ratio >= 0.9:
        score += 0.1
    return round(min(score, 1.0), 2)


def compute_alerts(sub: Dict, today: Optional[date] = None) -> List[Dict]:
    """Risk alerts for one stored subscription row. Pure."""
    today = today or date.today()
    if sub.get('is_cancelled') or sub.get('user_status') == 'dismissed':
        return []
    alerts = []
    nxt = _d(sub.get('next_expected_date'))
    status = sub.get('payment_status') or 'ok'
    amount = sub.get('estimated_amount')

    if status == 'failed':
        alerts.append({'type': 'failed_payment', 'severity': 'high',
                       'message': f"A payment of ₹{sub.get('last_failed_amount') or amount} failed — "
                                  "check your payment method or the service may be suspended."})
    if status == 'missed':
        alerts.append({'type': 'missed_payment', 'severity': 'medium',
                       'message': f"No charge seen since it was expected on {nxt.isoformat() if nxt else 'the due date'}. "
                                  "Was it cancelled or paid another way?"})
    changed = _d(sub.get('price_changed_at'))
    prev = sub.get('previous_amount')
    if changed and prev and (today - changed).days <= PRICE_ALERT_DAYS:
        if amount and amount > prev:
            alerts.append({'type': 'price_increase', 'severity': 'medium',
                           'message': f"Price went up from ₹{prev:g} to ₹{amount:g} on {changed.isoformat()}."})
    if status == 'trial':
        alerts.append({'type': 'trial', 'severity': 'medium',
                       'message': "Looks like a free trial or verification charge — it may convert to a paid plan."})
    converted = _d(sub.get('trial_converted_at'))
    if converted and (today - converted).days <= TRIAL_CONVERTED_ALERT_DAYS:
        alerts.append({'type': 'trial_converted', 'severity': 'medium',
                       'message': f"Trial converted to a paid plan on {converted.isoformat()}."})
    if nxt and status in ('ok', 'trial') and 0 <= (nxt - today).days <= UPCOMING_ALERT_DAYS:
        alerts.append({'type': 'upcoming_charge', 'severity': 'low',
                       'message': f"₹{amount:g} expected on {nxt.isoformat()}."})
    # Same rule Budget Coach uses, so "needs confirmation" and "counted as
    # a fixed cost" never disagree (legacy rows without a score count).
    if not counts_as_commitment(sub):
        alerts.append({'type': 'needs_confirmation', 'severity': 'low',
                       'message': "Is this a subscription? Confirm or dismiss it."})
    return alerts


def counts_as_commitment(sub: Dict) -> bool:
    """Should Budget Coach treat this as a fixed monthly commitment?"""
    if sub.get('is_cancelled') or sub.get('user_status') == 'dismissed':
        return False
    if sub.get('user_status') == 'confirmed':
        return True
    conf = sub.get('confidence')
    return conf is None or conf >= COUNTS_AS_COMMITMENT  # None: saved before confidence existed


class SubscriptionKiller:
    """
    Detect and analyze recurring subscription payments.
    Get AI verdict on whether to keep/review/cancel each.
    """

    MIN_OCCURRENCES = 2  # Min transactions to consider a subscription
    MAX_AMOUNT_VARIATION = STABLE_SPREAD

    # Legacy rows (before merchant normalization) still start with the
    # payment rail when the payee was never resolved — a peer transfer,
    # not an identified service.
    TRANSFER_RAIL_PREFIXES = {'upi', 'neft', 'imps', 'rtgs'}

    KNOWN_SUBSCRIPTION_KEYWORDS = {
        # Streaming / OTT
        'netflix', 'prime video', 'amazon prime', 'primevideo', 'amazonprime', 'hotstar',
        'disney', 'sonyliv', 'zee5', 'voot', 'jiocinema', 'jio cinema',
        'altbalaji', 'mxplayer', 'lionsgate', 'apple tv', 'hbo', 'sunnxt',
        'aha video', 'hoichoi',
        # Music
        'spotify', 'apple music', 'gaana', 'wynk', 'jiosaavn', 'saavn',
        'youtube music', 'youtube premium', 'tidal', 'soundcloud',
        # Telecom / Internet / DTH
        'jio', 'airtel', 'vodafone', 'vi', 'bsnl', 'tatasky', 'tata sky', 'tata play',
        'dish tv', 'd2h', 'act fibernet', 'hathway', 'excitel',
        # Cloud storage / software / productivity
        'icloud', 'google one', 'google drive', 'google play', 'dropbox',
        'microsoft 365', 'office 365', 'onedrive', 'adobe', 'canva',
        'notion', 'github', 'chatgpt', 'openai', 'claude.ai', 'anthropic',
        # Reading / audiobooks
        'kindle', 'audible', 'scribd', 'times prime',
        # Fitness / memberships
        'cult.fit', 'cultfit', "gold's gym", 'goldsgym', 'fitness',
        # Shopping / delivery memberships
        'flipkart plus', 'flipkart vip', 'swiggy one', 'zomato gold', 'zomato pro',
    }
    _KNOWN_RE = re.compile(
        r'(?<![a-z0-9])(' + '|'.join(sorted((re.escape(k) for k in KNOWN_SUBSCRIPTION_KEYWORDS),
                                            key=len, reverse=True)) + r')(?![a-z0-9])'
    )

    BILL_WORDS = re.compile(
        r'\b(rent|emi|loan|insurance|premium|electricity|power|water|gas|broadband|'
        r'maintenance|society|tuition|school|fees|sip|mutual\s+fund|lic)\b', re.I,
    )

    TX_COLUMNS = ('id, raw_text, merchant_key, counterparty_type, category, amount, '
                  'transaction_date, merchant_confidence, review_status, review_reasons')
    TX_COLUMNS_LEGACY = 'id, raw_text, merchant_key, counterparty_type, category, amount, transaction_date'

    # --------------------------------------------------------
    # Data loading
    # --------------------------------------------------------
    @staticmethod
    def _load_debits(user_id: str) -> List[Dict]:
        """All debits for the user, paged past PostgREST's 1000-row cap."""
        def fetch(columns):
            rows, offset = [], 0
            while True:
                batch = (
                    supabase.table('raw_transactions').select(columns)
                    .eq('user_id', user_id).eq('direction', 'debit')
                    .order('transaction_date')
                    .range(offset, offset + 999)
                    .execute().data or []
                )
                rows.extend(batch)
                if len(batch) < 1000:
                    return rows
                offset += 1000
        try:
            return fetch(SubscriptionKiller.TX_COLUMNS)
        except Exception:
            return fetch(SubscriptionKiller.TX_COLUMNS_LEGACY)  # migration 002 not applied yet

    @staticmethod
    def is_known_service(text: str) -> bool:
        probe = re.sub(r'[_\-]+', ' ', (text or '').lower())
        return bool(SubscriptionKiller._KNOWN_RE.search(probe))

    # --------------------------------------------------------
    # Detection
    # --------------------------------------------------------
    @staticmethod
    def classify_group(rows: List[Dict], today: Optional[date] = None) -> Optional[Dict]:
        """
        Decide whether one merchant's debits are a subscription, a bill, or
        ordinary repeat purchases (-> None). Pure — rows are plain dicts.
        Returns the detection dict, possibly with 'suspicious_txn_id' when the
        payee is unidentified.
        """
        today = today or date.today()
        rows = [r for r in rows if r.get('amount') and _d(r.get('transaction_date'))]
        if not rows:
            return None
        rows.sort(key=lambda r: _d(r['transaction_date']))
        latest = rows[-1]
        name = (latest.get('raw_text') or '').strip()
        key = latest.get('merchant_key')
        ctype = latest.get('counterparty_type') or ('unknown' if not key else 'merchant')
        mconf = latest.get('merchant_confidence')
        mconf = float(mconf) if mconf is not None else (0.9 if key else 0.3)

        if ctype == 'bank':
            return None  # ATM, card bill payments, charges — not commitments

        known = SubscriptionKiller.is_known_service(f'{name} {key or ""}')
        categories = [r.get('category') for r in rows if r.get('category')]
        bill_like = (categories.count('bills') > len(categories) / 2) or bool(SubscriptionKiller.BILL_WORDS.search(name))
        unidentified = ctype in ('unknown', 'gateway') or mconf < 0.5

        a = analyze_series([r['transaction_date'] for r in rows], [r['amount'] for r in rows], today)
        if not a:
            return None

        kind = 'subscription'
        cap = 1.0
        if a['cycles'] < 2 or a['regular'] is None:
            # One charge: only a recognized service is worth surfacing; cadence unknown.
            if not known:
                return None
            interval = 'monthly'
            nxt = None if a['is_trial'] else next_date(a['last_seen'], 'monthly')
            fit_ratio, regular = 0.0, False
        else:
            if not a['regular']:
                return None  # repeat purchases at random intervals
            interval, nxt, fit_ratio, regular = a['interval_type'], a['next_expected_date'], a['fit_ratio'], True
            if known:
                if not a['amount_stable']:
                    return None
            elif bill_like and not unidentified:
                kind = 'bill'  # utility bills may vary month to month
            elif ctype == 'person':
                if not a['amount_stable']:
                    return None
                kind, cap = 'bill', 0.55  # rent / fees to a person: ask the user
            elif unidentified:
                if not a['amount_stable']:
                    return None
                cap = 0.5  # a fixed charge from someone we can't identify
            else:
                # Identified merchant, not a known service: needs 3+ fixed charges
                if a['cycles'] < 3 or not a['amount_stable']:
                    return None

        confidence = compute_confidence(
            known_service=known, merchant_confidence=mconf, cycles=a['cycles'],
            amount_stable=a['amount_stable'], fit_ratio=fit_ratio,
            confident_bill=(kind == 'bill' and bill_like and not unidentified),
        )
        if a['cycles'] < 2:
            confidence = min(confidence, 0.45)
        confidence = min(confidence, cap)

        detection = {
            'merchant': name.lower(),
            'merchant_key': key,
            'display_name': name,
            'kind': kind,
            'estimated_amount': a['estimated_amount'],
            'occurrences': len(rows),
            'interval_type': interval,
            'first_seen': a['first_seen'].isoformat(),
            'last_seen': a['last_seen'].isoformat(),
            'next_expected_date': nxt.isoformat() if nxt else None,
            'confidence': confidence,
            'payment_status': a['payment_status'],
            'previous_amount': a['previous_amount'],
            'price_changed_at': a['price_changed_at'].isoformat() if a['price_changed_at'] else None,
            'trial_started_at': a['trial_started_at'].isoformat() if a['trial_started_at'] else None,
            'trial_converted_at': a['trial_converted_at'].isoformat() if a['trial_converted_at'] else None,
            'regular': regular,
        }
        if unidentified and regular and ctype != 'person':
            detection['suspicious_txn'] = latest
        return detection

    @staticmethod
    def _group_rows(rows: List[Dict]) -> Dict[str, List[Dict]]:
        groups: Dict[str, List[Dict]] = {}
        for tx in rows:
            reasons = tx.get('review_reasons') or []
            if tx.get('review_status') == 'pending' and 'possible_duplicate' in reasons:
                continue  # a probable duplicate would fake a 0-day gap
            key = tx.get('merchant_key')
            if not key:
                text = (tx.get('raw_text') or '').strip().lower()
                if not text or text.split(' ', 1)[0] in SubscriptionKiller.TRANSFER_RAIL_PREFIXES:
                    continue
                key = 'text:' + text
            groups.setdefault(key, []).append(tx)
        return groups

    @staticmethod
    def detect_from_transactions(user_id: str, today: Optional[date] = None) -> List[Dict]:
        """Analyze the user's debits and return detected subscriptions and bills."""
        try:
            rows = SubscriptionKiller._load_debits(user_id)
        except Exception as e:
            print(f"Detection error: {e}")
            return []
        out = []
        for group in SubscriptionKiller._group_rows(rows).values():
            try:
                det = SubscriptionKiller.classify_group(group, today)
            except Exception as e:
                print(f"Detection skipped a merchant: {e}")
                continue
            if det:
                out.append(det)
        return out

    @staticmethod
    def _flag_suspicious(user_id: str, tx: Dict) -> None:
        """Send the latest charge of an unidentified recurring payee to the Review inbox."""
        if tx.get('review_status') not in (None, 'pending') or not tx.get('id'):
            return
        reasons = list(tx.get('review_reasons') or [])
        if 'suspicious_recurring' in reasons:
            return
        reasons.append('suspicious_recurring')
        try:
            supabase.table('raw_transactions').update({
                'review_status': 'pending', 'review_reasons': reasons,
            }).eq('id', tx['id']).eq('user_id', user_id).execute()
        except Exception as e:
            print(f"Suspicious-recurring flag failed: {e}")

    @staticmethod
    def save_detected_subscriptions(user_id: str, subscriptions: List[Dict]) -> Dict:
        """
        Upsert detections without overriding what the user decided:
          * dismissed merchants are never re-created
          * user_status / cancelled flags are never overwritten
          * only rows that were merely 'detected' (not confirmed, not
            cancelled) are pruned when they stop qualifying; a confirmed
            subscription that stops charging stays and shows as missed
          * a recorded failed payment stays 'failed' until a newer charge
        """
        saved = pruned = 0
        try:
            try:
                existing = supabase.table('subscriptions').select(
                    'id, merchant, merchant_key, user_status, is_cancelled, payment_status, '
                    'last_failed_at, next_expected_date, interval_type'
                ).eq('user_id', user_id).execute().data or []
                legacy = False
            except Exception:
                existing = supabase.table('subscriptions').select('id, merchant, is_cancelled') \
                    .eq('user_id', user_id).execute().data or []
                legacy = True

            by_merchant = {r['merchant']: r for r in existing}
            by_key = {r['merchant_key']: r for r in existing if r.get('merchant_key')}
            dismissed = {r['merchant'] for r in existing if r.get('user_status') == 'dismissed'}
            dismissed_keys = {r['merchant_key'] for r in existing
                              if r.get('user_status') == 'dismissed' and r.get('merchant_key')}

            detected_merchants = set()
            for sub in subscriptions:
                if sub['merchant'] in dismissed or (sub.get('merchant_key') and sub['merchant_key'] in dismissed_keys):
                    continue
                prior = (by_key.get(sub.get('merchant_key')) if sub.get('merchant_key') else None) \
                    or by_merchant.get(sub['merchant'])
                merchant = prior['merchant'] if prior else sub['merchant']  # keep the row's identity stable
                detected_merchants.add(merchant)

                row = {
                    'user_id': user_id,
                    'merchant': merchant,
                    'estimated_amount': sub['estimated_amount'],
                    'occurrences': sub['occurrences'],
                    'interval_type': sub['interval_type'],
                    'first_seen': sub['first_seen'],
                    'last_seen': sub['last_seen'],
                    'next_expected_date': sub['next_expected_date'],
                    'updated_at': datetime.now().isoformat(),
                }
                if not legacy:
                    status = sub.get('payment_status', 'ok')
                    failed_at = _d((prior or {}).get('last_failed_at'))
                    if (prior or {}).get('payment_status') == 'failed' and failed_at \
                            and failed_at >= (_d(sub['last_seen']) or date.min):
                        status = 'failed'
                    row.update({
                        'merchant_key': sub.get('merchant_key'),
                        'kind': sub.get('kind', 'subscription'),
                        'confidence': sub.get('confidence'),
                        'payment_status': status,
                        'previous_amount': sub.get('previous_amount'),
                        'price_changed_at': sub.get('price_changed_at'),
                        'trial_started_at': sub.get('trial_started_at'),
                        'trial_converted_at': sub.get('trial_converted_at'),
                    })
                supabase.table('subscriptions').upsert(row, on_conflict='user_id,merchant').execute()
                saved += 1

                if sub.get('suspicious_txn'):
                    SubscriptionKiller._flag_suspicious(user_id, sub['suspicious_txn'])

            today = date.today()
            stale_ids = []
            for r in existing:
                if r['merchant'] in detected_merchants or r.get('is_cancelled'):
                    continue
                status = r.get('user_status', 'detected')
                if status == 'detected':
                    stale_ids.append(r['id'])
                elif status == 'confirmed' and r.get('payment_status') not in ('failed', 'missed'):
                    nxt = _d(r.get('next_expected_date'))
                    grace = INTERVALS.get(r.get('interval_type') or 'monthly', INTERVALS['monthly'])['grace']
                    if nxt and today > nxt + timedelta(days=grace):
                        supabase.table('subscriptions').update({'payment_status': 'missed'}) \
                            .eq('id', r['id']).eq('user_id', user_id).execute()
            if stale_ids:
                supabase.table('subscriptions').delete().in_('id', stale_ids).eq('user_id', user_id).execute()
                pruned = len(stale_ids)

            return {'success': True, 'saved': saved, 'pruned': pruned}
        except Exception as e:
            return {'success': False, 'error': str(e), 'saved': saved}

    @staticmethod
    def refresh(user_id: str) -> Dict:
        """Detect + save. Called after every import and by POST /subscriptions/detect."""
        detected = SubscriptionKiller.detect_from_transactions(user_id)
        result = SubscriptionKiller.save_detected_subscriptions(user_id, detected)
        result['detected'] = detected
        return result

    # --------------------------------------------------------
    # Reads
    # --------------------------------------------------------
    @staticmethod
    def get_user_subscriptions(user_id: str, include_cancelled: bool = False,
                               include_dismissed: bool = False) -> List[Dict]:
        """All subscriptions for a user, each with monthly_amount and alerts."""
        try:
            query = supabase.table('subscriptions').select('*').eq('user_id', user_id)
            if not include_cancelled:
                query = query.eq('is_cancelled', False)
            rows = query.order('estimated_amount', desc=True).execute().data or []
        except Exception as e:
            print(f"Get subscriptions error: {e}")
            return []
        today = date.today()
        out = []
        for r in rows:
            if r.get('user_status') == 'dismissed' and not include_dismissed:
                continue
            r['monthly_amount'] = round(monthly_equivalent(r.get('estimated_amount') or 0, r.get('interval_type')), 2)
            r['counts_as_commitment'] = counts_as_commitment(r)
            r['alerts'] = compute_alerts(r, today)
            out.append(r)
        return out

    # --------------------------------------------------------
    # User actions
    # --------------------------------------------------------
    @staticmethod
    def _set(user_id: str, subscription_id: str, fields: Dict) -> bool:
        try:
            resp = supabase.table('subscriptions').update(fields) \
                .eq('id', subscription_id).eq('user_id', user_id).execute()
            return bool(resp.data)
        except Exception as e:
            print(f"Subscription update error: {e}")
            return False

    @staticmethod
    def confirm(user_id: str, subscription_id: str) -> bool:
        """User says: yes, this is a real subscription / bill."""
        return SubscriptionKiller._set(user_id, subscription_id, {'user_status': 'confirmed'})

    @staticmethod
    def dismiss(user_id: str, subscription_id: str) -> bool:
        """User says: not a subscription. Kept (not deleted) so it is never re-detected."""
        return SubscriptionKiller._set(user_id, subscription_id, {'user_status': 'dismissed'})

    @staticmethod
    def mark_cancelled(user_id: str, subscription_id: str) -> bool:
        """Mark a subscription as cancelled by the user."""
        return SubscriptionKiller._set(user_id, subscription_id, {
            'is_cancelled': True, 'cancelled_at': datetime.now().isoformat(),
        })

    @staticmethod
    def unmark_cancelled(user_id: str, subscription_id: str) -> bool:
        """Restore a cancelled subscription."""
        return SubscriptionKiller._set(user_id, subscription_id, {'is_cancelled': False, 'cancelled_at': None})

    @staticmethod
    def record_failed_payment(user_id: str, merchant_key: str, amount: Optional[float],
                              at: Optional[datetime] = None) -> bool:
        """A failed/declined charge for a tracked recurring payment."""
        try:
            rows = supabase.table('subscriptions').select('id, user_status, is_cancelled') \
                .eq('user_id', user_id).eq('merchant_key', merchant_key).execute().data or []
        except Exception as e:
            print(f"Failed-payment lookup error: {e}")
            return False
        live = [r for r in rows if not r.get('is_cancelled') and r.get('user_status') != 'dismissed']
        if not live:
            return False
        return SubscriptionKiller._set(user_id, live[0]['id'], {
            'payment_status': 'failed',
            'last_failed_at': (at or datetime.now()).isoformat(),
            'last_failed_amount': amount,
        })

    # --------------------------------------------------------
    # Totals
    # --------------------------------------------------------
    @staticmethod
    def monthly_equivalent(amount: float, interval_type: Optional[str]) -> float:
        return monthly_equivalent(amount, interval_type)

    @staticmethod
    def calculate_savings(user_id: str) -> Dict:
        """
        Totals for the subscriptions card. "Active" means counted as a real
        commitment (confirmed or high confidence) — unconfirmed detections are
        reported separately so the totals match what the user has accepted.
        Dismissed rows are excluded.
        """
        try:
            subs = SubscriptionKiller.get_user_subscriptions(user_id, include_cancelled=True)
            active = [s for s in subs if s['counts_as_commitment']]
            cancelled = [s for s in subs if s.get('is_cancelled')]
            unconfirmed = [s for s in subs if not s.get('is_cancelled') and not s['counts_as_commitment']]
            active_total = sum(s['monthly_amount'] for s in active)
            cancelled_total = sum(s['monthly_amount'] for s in cancelled)
            return {
                'monthly_active': round(active_total, 2),
                'monthly_cancelled': round(cancelled_total, 2),
                'annual_active': round(active_total * 12, 2),
                'annual_savings': round(cancelled_total * 12, 2),
                'total_active': len(active),
                'total_cancelled': len(cancelled),
                'needs_confirmation': len(unconfirmed),
                'monthly_unconfirmed': round(sum(s['monthly_amount'] for s in unconfirmed), 2),
                'alerts': sum(1 for s in subs for a in s['alerts'] if a['severity'] in ('medium', 'high')),
            }
        except Exception:
            return {
                'monthly_active': 0, 'monthly_cancelled': 0, 'annual_active': 0,
                'annual_savings': 0, 'total_active': 0, 'total_cancelled': 0,
                'needs_confirmation': 0, 'monthly_unconfirmed': 0, 'alerts': 0,
            }
