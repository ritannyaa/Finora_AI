"""
Cash Flow Intelligence — a day-by-day forecast of the user's balance up to
the next payday (or a chosen horizon), and early warning of shortages.

Builds on Budget Coach's cash-flow primitives instead of re-deriving them:
  detect_income        expected salary amount and next pay date
  get_available_balance  latest known balance (statement/SMS/manual)
  upcoming_bills       committed subscriptions / bills still to be paid
  counted_debit        what counts as spending (no card-bill payments,
                       savings transfers or unresolved duplicates)

What is new here is the projection:
  start balance (ACTUAL)  + predicted income events
                          - committed bills on their due dates
                          - predicted everyday spending (from the last 90 days)
giving an expected path plus a low/high band, the balance left before
payday, the lowest point, and the first day money may run short.

Everything predicted is labelled as such, with a confidence level and the
assumptions it rests on. Nothing here writes to transactions or balances.
"""

from calendar import monthrange
from copy import deepcopy
from datetime import date, timedelta
from statistics import mean
from typing import Dict, List, Optional, Set

from backend.services.intelligence_common import (
    AlertStore, SchemaMissing, add_months, amt, fmt_inr, load_profile, load_transactions,
    money, percentile, to_date,
)

HISTORY_DAYS = 90
MIN_HISTORY_DAYS = 14          # below this no spending run-rate is estimated
MEDIUM_HISTORY_DAYS = 30
HIGH_HISTORY_DAYS = 60
DEFAULT_HORIZON_DAYS = 30
MIN_HORIZON_DAYS = 7
MAX_HORIZON_DAYS = 90
PAYDAY_HORIZON_MAX_DAYS = 45   # same rule Budget Coach uses for "budget to next payday"
OUTLIER_PERCENTILE = 95


# ------------------------------------------------------------
# Pure calculations
# ------------------------------------------------------------

def default_horizon_end(today: date, income: Dict, horizon_days: Optional[int] = None) -> date:
    """Through the day before the next payday when that is near, else 30 days; 7..90 days."""
    if horizon_days:
        days = max(MIN_HORIZON_DAYS, min(MAX_HORIZON_DAYS, int(horizon_days)))
        return today + timedelta(days=days)
    nxt = to_date(income.get('next_income_date'))
    if nxt and 0 < (nxt - today).days <= PAYDAY_HORIZON_MAX_DAYS:
        return max(today + timedelta(days=MIN_HORIZON_DAYS), nxt - timedelta(days=1))
    return today + timedelta(days=DEFAULT_HORIZON_DAYS)


def spending_model(rows: List[Dict], excluded_ids: Set[str], subs: List[Dict], today: date) -> Dict:
    """
    Everyday (variable) spending per day, learnt from the last 90 days.

    Fixed commitments are excluded (they are projected on their own due
    dates), so nothing is counted twice. Daily totals are capped at the
    95th percentile so one big purchase does not inflate the forecast.
    The band comes from the spread of rolling 7-day totals (P25..P75).
    """
    from backend.services.budget_coach import counted_debit, _sub_matches
    from backend.services.subscription_killer import counts_as_commitment

    window_start = today - timedelta(days=HISTORY_DAYS)
    dated = [(to_date(r.get('transaction_date')), r) for r in rows]
    dated = [(d, r) for d, r in dated if d and window_start <= d < today]
    if not dated:
        return {'history_days': 0, 'per_weekday': None, 'daily_expected': 0.0,
                'daily_low': 0.0, 'daily_high': 0.0}

    # Days before the user's first transaction are "no data", not "₹0 spent".
    first = min(d for d, _ in dated)
    history_days = (today - first).days
    commitments = [s for s in subs if counts_as_commitment(s)]

    daily: Dict[date, float] = {first + timedelta(days=i): 0.0 for i in range(history_days)}
    for d, r in dated:
        if counted_debit(r, excluded_ids) and not any(_sub_matches(r, s) for s in commitments):
            daily[d] += amt(r)

    totals = list(daily.values())
    if history_days < MIN_HISTORY_DAYS:
        return {'history_days': history_days, 'per_weekday': None, 'daily_expected': 0.0,
                'daily_low': 0.0, 'daily_high': 0.0}

    cap = percentile(totals, OUTLIER_PERCENTILE) or 0.0
    capped = {d: min(v, cap) for d, v in daily.items()}
    daily_expected = mean(capped.values())

    by_weekday: Dict[int, List[float]] = {}
    for d, v in capped.items():
        by_weekday.setdefault(d.weekday(), []).append(v)
    per_weekday = None
    if all(len(by_weekday.get(w, [])) >= 3 for w in range(7)):
        per_weekday = {w: mean(v) for w, v in by_weekday.items()}

    ordered = [capped[d] for d in sorted(capped)]
    weekly = [sum(ordered[i:i + 7]) for i in range(0, len(ordered) - 6)]
    daily_low = (percentile(weekly, 25) or 0.0) / 7
    daily_high = (percentile(weekly, 75) or 0.0) / 7
    return {
        'history_days': history_days,
        'per_weekday': per_weekday,
        'daily_expected': daily_expected,
        'daily_low': min(daily_low, daily_expected),
        'daily_high': max(daily_high, daily_expected),
    }


def income_events(income: Dict, today: date, horizon_end: date) -> List[Dict]:
    """Predicted salary credits inside the horizon. Never invents an amount or a date."""
    nxt = to_date(income.get('next_income_date'))
    amount = income.get('expected_amount')
    if not nxt or not amount or income.get('source') not in ('detected', 'profile'):
        return []
    pay_day = int(income.get('pay_day') or nxt.day)
    out, d, i = [], nxt, 0
    while d <= horizon_end:
        if d > today:
            out.append({'date': d.isoformat(), 'amount': round(float(amount), 2), 'direction': 'credit',
                        'label': 'Expected salary' if income.get('source') == 'detected' else 'Expected income',
                        'kind': 'predicted'})
        i += 1
        d = add_months(nxt, i, pay_day)
    return out


def forecast_cash_flow(*, today: date, horizon_end: date, rows: List[Dict], excluded_ids: Set[str],
                       income: Dict, subs: List[Dict], balance: Optional[Dict],
                       emergency_buffer: Optional[float],
                       adjustments: Optional[Dict] = None) -> Dict:
    """
    The forecast. Pure: inputs are copied, never modified.

    adjustments (used only by the what-if simulator, always hypothetical):
      events:           [{'date', 'amount', 'direction', 'label'}]
      daily_spend_delta: extra (or less, if negative) spending per day
    """
    from backend.services.budget_coach import upcoming_bills

    rows, subs = deepcopy(rows), deepcopy(subs)
    adjustments = adjustments or {}
    horizon_end = max(horizon_end, today + timedelta(days=1))
    model = spending_model(rows, excluded_ids, subs, today)
    insufficient = model['history_days'] < MIN_HISTORY_DAYS

    bills = upcoming_bills(subs, rows, today, horizon_end)
    incomes = income_events(income, today, horizon_end)
    extra = [{**e, 'kind': 'hypothetical'} for e in adjustments.get('events') or []]
    spend_delta = float(adjustments.get('daily_spend_delta') or 0.0)

    # Bills already due (or due today) but not yet seen are expected tomorrow.
    first_day = today + timedelta(days=1)
    events_by_day: Dict[date, List[Dict]] = {}
    for b in bills:
        d = max(to_date(b['due_date']), first_day)
        events_by_day.setdefault(d, []).append({
            'date': d.isoformat(), 'amount': b['amount'], 'direction': 'debit',
            'label': b['name'] or 'Bill', 'kind': 'predicted', 'source': b['kind'],
            'due_date': b['due_date'], 'subscription_id': b.get('subscription_id')})
    for e in incomes:
        events_by_day.setdefault(to_date(e['date']), []).append(e)
    for e in extra:
        d = max(to_date(e.get('date')) or first_day, first_day)
        events_by_day.setdefault(d, []).append({**e, 'date': d.isoformat()})

    has_balance = balance is not None and balance.get('amount') is not None
    start = float(balance['amount']) if has_balance else 0.0
    buffer = float(emergency_buffer) if emergency_buffer is not None else 0.0

    def day_spend(d: date) -> float:
        if insufficient:
            return 0.0
        if model['per_weekday']:
            return model['per_weekday'][d.weekday()]
        return model['daily_expected']

    exp = low = high = start  # low = high spending path, high = low spending path
    points = [{'date': today.isoformat(), 'expected': round(start, 2), 'low': round(start, 2),
               'high': round(start, 2), 'kind': 'actual' if has_balance else 'baseline', 'events': []}]
    spend_total = 0.0
    lowest = {'date': today.isoformat(), 'expected': round(start, 2)}
    shortage = None
    below_buffer = None
    pessimistic_negative = None
    bills_unfunded = []

    d = first_day
    while d <= horizon_end:
        todays = events_by_day.get(d, [])
        net_events = sum(e['amount'] if e['direction'] == 'credit' else -e['amount'] for e in todays)
        s = max(0.0, day_spend(d) + spend_delta)
        spend_total += s
        s_low = 0.0 if insufficient else max(0.0, model['daily_high'] + spend_delta)
        s_high = 0.0 if insufficient else max(0.0, model['daily_low'] + spend_delta)
        exp += net_events - s
        low += net_events - s_low
        high += net_events - s_high
        points.append({'date': d.isoformat(), 'expected': round(exp, 2), 'low': round(low, 2),
                       'high': round(high, 2), 'kind': 'predicted', 'events': todays})
        if has_balance:
            if exp < lowest['expected']:
                lowest = {'date': d.isoformat(), 'expected': round(exp, 2)}
            if shortage is None and exp < 0:
                shortage = d
            if below_buffer is None and buffer > 0 and exp < buffer:
                below_buffer = d
            if pessimistic_negative is None and low < 0:
                pessimistic_negative = d
            for e in todays:
                if e['direction'] == 'debit' and e.get('source') in ('bill', 'subscription') and exp < 0:
                    bills_unfunded.append({'name': e['label'], 'amount': e['amount'], 'date': e['date']})
        d += timedelta(days=1)

    nxt_income = to_date(income.get('next_income_date'))
    before_payday = None
    if nxt_income and today < nxt_income <= horizon_end + timedelta(days=1):
        target = (nxt_income - timedelta(days=1)).isoformat()
        before_payday = next((p for p in points if p['date'] == target), None)

    # ---- confidence & assumptions ------------------------------------
    hd = model['history_days']
    stale = bool(balance and balance.get('stale'))
    if insufficient:
        confidence = 'low'
    elif hd >= HIGH_HISTORY_DAYS and has_balance and not stale and income.get('source') == 'detected':
        confidence = 'high'
    elif hd >= MEDIUM_HISTORY_DAYS and (has_balance or income.get('expected_amount')):
        confidence = 'medium'
    else:
        confidence = 'low'

    assumptions = []
    if has_balance:
        assumptions.append(f"Starts from your balance of {fmt_inr(start)} as of {balance.get('as_of')}"
                           f"{' (more than a week old)' if stale else ''}.")
    else:
        assumptions.append("Your current balance is unknown, so this shows the net change in cash, "
                           "not a balance. Add your balance in Budget settings for a full forecast.")
    if incomes:
        assumptions.append(f"Assumes {fmt_inr(incomes[0]['amount'])} income arrives on "
                           f"{incomes[0]['date']} ({income.get('source')}).")
    elif not income.get('expected_amount'):
        assumptions.append("No regular income detected or set, so no income is assumed.")
    elif income.get('next_income_date'):
        assumptions.append(f"Your next income is expected on {income['next_income_date']}; "
                           "this forecast covers the days before it.")
    if insufficient:
        assumptions.append(f"Only {hd} day(s) of history, so everyday spending is not estimated — "
                           "only known bills and income are projected.")
    else:
        assumptions.append(f"Everyday spending of about {fmt_inr(model['daily_expected'])}/day, "
                           f"learnt from your last {hd} days (one-off large days capped).")
    if bills:
        assumptions.append("Committed bills and subscriptions are taken on their expected dates.")
    assumptions.append("Only regular income is projected; refunds and other credits are not assumed.")

    status, message = _status(has_balance, shortage, below_buffer, pessimistic_negative, buffer,
                              before_payday, nxt_income)

    return {
        'mode': 'balance' if has_balance else 'net_change',
        'today': today.isoformat(),
        'horizon_end': horizon_end.isoformat(),
        'confidence': confidence,
        'insufficient_history': insufficient,
        'history_days': hd,
        'starting_balance': ({'amount': money(start), 'as_of': balance.get('as_of'), 'source': balance.get('source'),
                              'stale': stale, 'kind': 'actual'} if has_balance else None),
        'income': {'next_date': income.get('next_income_date'), 'expected_amount': income.get('expected_amount'),
                   'source': income.get('source'), 'kind': 'predicted'},
        'spending_model': {'daily_expected': money(model['daily_expected']), 'daily_low': money(model['daily_low']),
                           'daily_high': money(model['daily_high']), 'kind': 'predicted'},
        'totals': {
            'income': money(sum(e['amount'] for e in incomes)),
            'bills': money(sum(b['amount'] for b in bills)),
            'everyday_spending': money(spend_total),
            'hypothetical': money(sum(e['amount'] if e.get('direction') == 'credit' else -e['amount'] for e in extra)),
            'kind': 'predicted',
        },
        'upcoming_bills': bills,
        'income_events': incomes,
        'points': points,
        'end_balance': {'expected': points[-1]['expected'], 'low': points[-1]['low'], 'high': points[-1]['high'],
                        'kind': 'predicted'},
        'before_payday': ({'date': before_payday['date'], 'expected': before_payday['expected'],
                           'low': before_payday['low'], 'high': before_payday['high'], 'kind': 'predicted'}
                          if before_payday else None),
        'lowest_point': {**lowest, 'kind': 'predicted'} if has_balance else None,
        'shortage': {
            'date': shortage.isoformat() if shortage else None,
            'below_buffer_date': below_buffer.isoformat() if below_buffer else None,
            'possible_date': pessimistic_negative.isoformat() if pessimistic_negative else None,
            'bills_at_risk': bills_unfunded,
            'emergency_buffer': money(buffer),
            'kind': 'predicted',
        } if has_balance else None,
        'status': status,
        'message': message,
        'assumptions': assumptions,
    }


def _status(has_balance, shortage, below_buffer, possible, buffer, before_payday, nxt_income):
    if not has_balance:
        return 'unknown_balance', "Add your current balance to see whether your money lasts until payday."
    if shortage:
        return 'shortage', (f"At your usual pace your balance may run out around {shortage.isoformat()}"
                            f"{' — before your next payday' if nxt_income and shortage < nxt_income else ''}.")
    if below_buffer:
        return 'below_buffer', (f"Your balance may dip below your {fmt_inr(buffer)} emergency buffer "
                                f"around {below_buffer.isoformat()}.")
    if possible:
        return 'at_risk', ("You should be fine at your usual pace, but a heavier-spending stretch could "
                           f"run your balance out around {possible.isoformat()}.")
    if before_payday:
        return 'ok', f"About {fmt_inr(before_payday['expected'])} is likely left the day before payday."
    return 'ok', "Your balance looks sufficient for this period."


def shortage_alert(forecast: Dict) -> Optional[Dict]:
    """The alert to keep for a predicted shortage, or None. One per pay cycle."""
    sh = forecast.get('shortage') or {}
    if forecast.get('mode') != 'balance' or not (sh.get('date') or sh.get('below_buffer_date')):
        return None
    cycle = (forecast.get('income') or {}).get('next_date') or forecast['horizon_end']
    if sh.get('date'):
        severity = 'high' if forecast['confidence'] != 'low' else 'medium'
        title = 'Possible cash shortage before payday'
        message = (f"At your usual pace your balance may run out around {sh['date']}. "
                   f"Lowest projected balance: {fmt_inr(forecast['lowest_point']['expected'])}.")
    else:
        severity = 'medium' if forecast['confidence'] != 'low' else 'low'
        title = 'Balance may dip below your emergency buffer'
        message = (f"Your balance may fall below your {fmt_inr(sh['emergency_buffer'])} buffer around "
                   f"{sh['below_buffer_date']}.")
    return {
        'kind': 'cash_flow', 'type': 'cash_shortage' if sh.get('date') else 'below_buffer',
        'severity': severity, 'confidence': {'high': 0.85, 'medium': 0.7, 'low': 0.5}[forecast['confidence']],
        'title': title, 'message': message,
        'evidence': {'shortage_date': sh.get('date'), 'below_buffer_date': sh.get('below_buffer_date'),
                     'lowest_point': forecast.get('lowest_point'), 'confidence': forecast['confidence'],
                     'starting_balance': forecast.get('starting_balance')},
        'transaction_id': None, 'period_key': cycle,
        'dedupe_key': f"cash_flow:shortage:{cycle}",
    }


# ------------------------------------------------------------
# I/O shell
# ------------------------------------------------------------

class CashFlowForecaster:

    @staticmethod
    def load_inputs(user_id: str, today: Optional[date] = None) -> Dict:
        """Everything the forecast needs, read once (also reused by the simulator)."""
        from backend.services.budget_coach import BudgetCoach, detect_income
        from backend.services.subscription_killer import SubscriptionKiller
        from dateutil.relativedelta import relativedelta

        today = today or date.today()
        profile = load_profile(user_id)
        since = min(today - timedelta(days=HISTORY_DAYS + 1),
                    today.replace(day=1) - relativedelta(months=4))
        rows = load_transactions(user_id, since)
        return {
            'today': today,
            'rows': rows,
            'excluded_ids': BudgetCoach.savings_transfer_ids(user_id),
            'income': detect_income([r for r in rows if r.get('direction') == 'credit'], profile, today),
            'subs': SubscriptionKiller.get_user_subscriptions(user_id),
            'balance': BudgetCoach.get_available_balance(user_id, profile, today),
            'emergency_buffer': profile.get('emergency_buffer'),
            'profile': profile,
        }

    @staticmethod
    def forecast_from_inputs(inputs: Dict, horizon_days: Optional[int] = None,
                             adjustments: Optional[Dict] = None) -> Dict:
        return forecast_cash_flow(
            today=inputs['today'],
            horizon_end=default_horizon_end(inputs['today'], inputs['income'], horizon_days),
            rows=inputs['rows'], excluded_ids=inputs['excluded_ids'], income=inputs['income'],
            subs=inputs['subs'], balance=inputs['balance'], emergency_buffer=inputs['emergency_buffer'],
            adjustments=adjustments,
        )

    @staticmethod
    def get_forecast(user_id: str, horizon_days: Optional[int] = None, today: Optional[date] = None,
                     record_alert: bool = True) -> Dict:
        inputs = CashFlowForecaster.load_inputs(user_id, today)
        result = CashFlowForecaster.forecast_from_inputs(inputs, horizon_days)
        result['alert_recorded'] = False
        alert = shortage_alert(result) if record_alert else None
        if alert:
            try:
                stats = AlertStore.upsert(user_id, [alert])
                result['alert_recorded'] = bool(stats['created'] or stats['updated'])
            except SchemaMissing:
                result['alerts_unavailable'] = 'migration_003_missing'
            except Exception as e:
                print(f"Shortage alert not saved: {e}")  # the forecast itself still returns
        return result
