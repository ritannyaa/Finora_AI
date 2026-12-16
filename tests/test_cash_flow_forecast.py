import copy
from datetime import date, timedelta

from backend.services.cash_flow_forecast import (
    default_horizon_end, forecast_cash_flow, income_events, shortage_alert, spending_model,
)
from tests.intel_helpers import RENT, daily_spend, tx

TODAY = date(2026, 12, 10)
INCOME = {'expected_amount': 60000.0, 'next_income_date': '2027-01-01', 'pay_day': 1, 'source': 'detected'}


def _balance(amount, as_of=TODAY, stale=False):
    return {'amount': amount, 'as_of': as_of.isoformat(), 'source': 'manual', 'stale': stale, 'accounts': []}


def _history(days=90):
    rows = daily_spend(TODAY, days)
    # Rent is a committed bill: projected on its due date, never in the everyday run-rate.
    rows += [tx('r10', 18000, date(2026, 10, 20), 'transfers', key='person:suresh_b'),
             tx('r11', 18000, date(2026, 11, 20), 'transfers', key='person:suresh_b')]
    return rows


def _forecast(balance, rows=None, subs=None, income=INCOME, buffer=None, horizon_end=None, adjustments=None):
    return forecast_cash_flow(
        today=TODAY, horizon_end=horizon_end or default_horizon_end(TODAY, income),
        rows=_history() if rows is None else rows, excluded_ids=set(), income=income,
        subs=[RENT] if subs is None else subs, balance=balance, emergency_buffer=buffer,
        adjustments=adjustments)


def test_balance_before_payday_counts_everyday_spending_and_bills_once():
    f = _forecast(_balance(40000))
    # 21 days (11..31 Dec) x ₹500 everyday spending + ₹18,000 rent on the 20th
    assert f['horizon_end'] == '2026-12-31'
    assert f['spending_model']['daily_expected'] == 500.0       # rent excluded from the run-rate
    assert f['before_payday'] == {'date': '2026-12-31', 'expected': 11500.0, 'low': 11500.0,
                                  'high': 11500.0, 'kind': 'predicted'}
    assert f['totals']['bills'] == 18000.0
    assert f['status'] == 'ok'
    assert f['shortage']['date'] is None
    assert f['starting_balance']['kind'] == 'actual'
    assert f['points'][0]['kind'] == 'actual' and f['points'][1]['kind'] == 'predicted'
    assert f['confidence'] == 'high'


def test_predicts_shortage_date_and_the_bill_at_risk():
    f = _forecast(_balance(20000))
    # 20000 - 10 x 500 = 15000 on the 20th, then rent 18000 -> -3000
    assert f['shortage']['date'] == '2026-12-20'
    assert f['status'] == 'shortage'
    assert f['lowest_point']['date'] == '2026-12-31'
    assert f['shortage']['bills_at_risk'] == [{'name': 'Suresh B', 'amount': 18000.0, 'date': '2026-12-20'}]
    alert = shortage_alert(f)
    assert alert['dedupe_key'] == 'cash_flow:shortage:2027-01-01'
    assert alert['severity'] == 'high' and alert['kind'] == 'cash_flow'
    assert 'may run out' in alert['message']  # a prediction, never stated as certain


def test_emergency_buffer_breach_is_reported_before_a_shortage():
    f = _forecast(_balance(32000), buffer=5000)
    # end: 32000 - 10500 - 18000 = 3500 -> above zero, below the ₹5,000 buffer
    assert f['shortage']['date'] is None
    assert f['shortage']['below_buffer_date'] == '2026-12-29'  # 14000 - 19 x 500 = 4500
    assert f['status'] == 'below_buffer'
    assert shortage_alert(f)['type'] == 'below_buffer'


def test_bill_already_paid_this_cycle_is_not_projected_again():
    rows = _history() + [tx('r12', 18000, date(2026, 12, 5), 'transfers', key='person:suresh_b')]
    f = _forecast(_balance(40000), rows=rows)
    assert f['totals']['bills'] == 0.0
    assert f['before_payday']['expected'] == 29500.0  # 40000 - 21 x 500


def test_unknown_balance_switches_to_net_change_and_makes_no_shortage_claim():
    f = _forecast(None)
    assert f['mode'] == 'net_change'
    assert f['starting_balance'] is None and f['shortage'] is None and f['lowest_point'] is None
    assert f['status'] == 'unknown_balance'
    assert f['before_payday']['expected'] == -28500.0  # net change, not a balance
    assert shortage_alert(f) is None
    assert any('balance is unknown' in a for a in f['assumptions'])


def test_insufficient_history_does_not_estimate_everyday_spending():
    f = _forecast(_balance(40000), rows=daily_spend(TODAY, 10))
    assert f['insufficient_history'] is True
    assert f['confidence'] == 'low'
    assert f['totals']['everyday_spending'] == 0.0
    assert f['totals']['bills'] == 18000.0  # known bills are still projected
    assert any('Only 10 day(s) of history' in a for a in f['assumptions'])


def test_no_history_at_all():
    f = _forecast(_balance(40000), rows=[], subs=[])
    assert f['history_days'] == 0 and f['insufficient_history']
    assert f['before_payday']['expected'] == 40000.0


def test_one_large_purchase_does_not_inflate_the_run_rate():
    rows = daily_spend(TODAY, 90)
    rows[3]['amount'] = 50000  # one laptop day
    model = spending_model(rows, set(), [], TODAY)
    assert model['daily_expected'] == 500.0


def test_days_before_first_transaction_are_not_counted_as_zero_spend():
    model = spending_model(daily_spend(TODAY, 40), set(), [], TODAY)
    assert model['history_days'] == 40
    assert model['daily_expected'] == 500.0


def test_excluded_rows_and_pending_duplicates_are_not_spending():
    rows = daily_spend(TODAY, 30)
    rows += [tx('cc', 30000, TODAY - timedelta(days=2), 'transfers', key='card_payment'),
             tx('sv', 5000, TODAY - timedelta(days=3), 'transfers'),
             tx('dup', 500, TODAY - timedelta(days=1), duplicate_of='d1', review_status='pending')]
    model = spending_model(rows, {'sv'}, [], TODAY)
    assert model['daily_expected'] == 500.0


def test_income_is_never_invented():
    assert income_events({'expected_amount': None, 'next_income_date': '2026-12-31', 'source': None},
                         TODAY, date(2027, 3, 1)) == []
    assert income_events({'expected_amount': 50000, 'next_income_date': None, 'source': 'profile'},
                         TODAY, date(2027, 3, 1)) == []


def test_pay_day_31_clamps_to_month_end_including_leap_years():
    inc = {'expected_amount': 50000, 'next_income_date': '2027-01-31', 'pay_day': 31, 'source': 'detected'}
    assert [e['date'] for e in income_events(inc, TODAY, date(2027, 3, 31))] == \
        ['2027-01-31', '2027-02-28', '2027-03-31']
    inc_leap = {**inc, 'next_income_date': '2028-01-31'}
    assert [e['date'] for e in income_events(inc_leap, date(2028, 1, 10), date(2028, 3, 1))] == \
        ['2028-01-31', '2028-02-29']


def test_income_inside_horizon_raises_the_balance():
    f = _forecast(_balance(40000), horizon_end=date(2027, 1, 5))
    jan1 = next(p for p in f['points'] if p['date'] == '2027-01-01')
    assert any(e['label'] == 'Expected salary' and e['kind'] == 'predicted' for e in jan1['events'])
    assert jan1['expected'] == 40000 - 22 * 500 - 18000 + 60000


def test_default_horizon_rules():
    assert default_horizon_end(TODAY, INCOME) == date(2026, 12, 31)
    assert default_horizon_end(TODAY, {'next_income_date': None}) == TODAY + timedelta(days=30)
    assert default_horizon_end(TODAY, {'next_income_date': '2027-03-01'}) == TODAY + timedelta(days=30)
    assert default_horizon_end(TODAY, INCOME, horizon_days=500) == TODAY + timedelta(days=90)
    assert default_horizon_end(TODAY, INCOME, horizon_days=1) == TODAY + timedelta(days=7)
    near = {'next_income_date': '2026-12-12'}
    assert default_horizon_end(TODAY, near) == TODAY + timedelta(days=7)  # at least a week


def test_stale_balance_lowers_confidence_and_says_so():
    f = _forecast(_balance(40000, as_of=TODAY - timedelta(days=10), stale=True))
    assert f['confidence'] == 'medium'
    assert 'more than a week old' in f['assumptions'][0]


def test_hypothetical_adjustments_never_touch_the_inputs():
    rows, subs = _history(), [copy.deepcopy(RENT)]
    snapshot = copy.deepcopy((rows, subs))
    f = forecast_cash_flow(today=TODAY, horizon_end=date(2026, 12, 31), rows=rows, excluded_ids=set(),
                           income=INCOME, subs=subs, balance=_balance(40000), emergency_buffer=None,
                           adjustments={'events': [{'date': '2026-12-15', 'amount': 5000, 'direction': 'debit',
                                                    'label': 'Phone'}], 'daily_spend_delta': 100})
    assert (rows, subs) == snapshot
    assert f['before_payday']['expected'] == 40000 - 21 * 600 - 18000 - 5000
    assert f['totals']['hypothetical'] == -5000.0


def test_day_end_balance_is_found_without_created_at():
    """Schemas without raw_transactions.created_at: the day's last balance comes from the balance chain."""
    from backend.services.budget_coach import mark_day_end_balances, resolve_balance
    rows = [  # same day, returned in arbitrary order; true order is A -> B -> C
        {'balance_after': 60482.0, 'amount': 1850, 'direction': 'debit', 'transaction_date': '2026-12-07'},  # C
        {'balance_after': 62675.0, 'amount': 900, 'direction': 'debit', 'transaction_date': '2026-12-07'},   # A
        {'balance_after': 62332.0, 'amount': 343, 'direction': 'debit', 'transaction_date': '2026-12-07'},   # B
    ]
    mark_day_end_balances(rows)
    bal = resolve_balance(rows, [], {}, date(2026, 12, 8))
    assert bal['amount'] == 60482.0
