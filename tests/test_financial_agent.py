import copy
from datetime import date, timedelta
from decimal import Decimal

import pytest

from backend.services import financial_agent as fa
from backend.services.financial_agent import (
    FinancialAgent, build_insights, classify_keywords, narrate, narration_is_faithful, parse_amount,
    parse_question, simulate,
)
from backend.services.goals_planner import goal_progress
from tests.intel_helpers import RENT, daily_spend, install_fake_db, tx

TODAY = date(2026, 12, 10)
INCOME = {'expected_amount': 60000.0, 'next_income_date': '2027-01-01', 'pay_day': 1, 'source': 'detected'}


def _inputs(balance=120000, buffer=10000, income=INCOME):
    rows = daily_spend(TODAY, 90) + [tx('r11', 18000, date(2026, 11, 20), 'transfers', key='person:suresh_b')]
    return {'today': TODAY, 'rows': rows, 'excluded_ids': set(), 'income': income, 'subs': [copy.deepcopy(RENT)],
            'balance': ({'amount': balance, 'as_of': TODAY.isoformat(), 'source': 'manual', 'stale': False}
                        if balance is not None else None),
            'emergency_buffer': buffer, 'profile': {}}


def _goals_ctx(capacity=12000.0, pace_contribs=()):
    goal = {'id': 'g1', 'name': 'Laptop', 'target_amount': 100000, 'initial_amount': 0, 'priority': 1,
            'start_date': '2026-09-10', 'created_at': '2026-09-10', 'target_date': '2027-10-10', 'status': 'active'}
    contribs = [{'goal_id': 'g1', 'amount': a, 'contributed_on': d} for d, a in pace_contribs]
    goal['progress'] = goal_progress(goal, contribs, [], TODAY)
    cap = {'monthly': capacity, 'months': [], 'kind': 'predicted'} if capacity is not None else None
    return {'goals': [goal], 'active': [goal], 'capacity': cap, 'allocation': {'g1': capacity}, 'category_cuts': []}


# --- understanding questions ------------------------------------------------------

@pytest.mark.parametrize('text,expected', [
    ('Can I afford a ₹50,000 phone this month?', Decimal('50000')),
    ('Can I afford a Rs. 50000 phone', Decimal('50000')),
    ('What happens if I spend an additional ₹5,000 every month?', Decimal('5000')),
    ('What if I increase my monthly savings by ₹2,000?', Decimal('2000')),
    ('buy a laptop for 75k', Decimal('75000')),
    ('a 1.5 lakh bike', Decimal('150000')),
    ('Save ₹1,00,000 for a laptop within 10 months', Decimal('100000')),
    ('a car for 2 crore', Decimal('20000000')),
    ('Will purchasing a laptop affect my bills?', None),
    ('spend 20% more for 3 months', None),
])
def test_amounts_are_read_deterministically(text, expected):
    assert parse_amount(text) == (expected.quantize(Decimal('0.01')) if expected is not None else None)


@pytest.mark.parametrize('text,expected', [
    ('Can I afford a ₹50,000 phone this month?', 'one_time_purchase'),
    ('What happens if I spend an additional ₹5,000 every month?', 'recurring_spend'),
    ('What if I increase my monthly savings by ₹2,000?', 'increase_savings'),
    ('Will purchasing a laptop affect my upcoming bills or savings goals?', 'one_time_purchase'),
    ('hello there', None),
])
def test_scenario_keywords(text, expected):
    assert classify_keywords(text) == expected


def test_questions_without_an_amount_ask_for_one():
    q = parse_question('Will purchasing a laptop affect my upcoming bills or savings goals?')
    assert q['ok'] is False and q['type'] == 'one_time_purchase' and '₹' in q['clarify']
    assert parse_question('what is the weather')['ok'] is False


def test_llm_type_is_used_but_the_amount_never_comes_from_it():
    q = parse_question('could I manage ₹3,000 more on going out each month', llm_type='recurring_spend')
    assert q == {'ok': True, 'type': 'recurring_spend', 'amount': Decimal('3000.00'), 'weekly_converted': False}
    assert parse_question('Can I afford ₹500 shoes', llm_type='made_up')['type'] == 'one_time_purchase'


def test_weekly_amounts_become_monthly():
    q = parse_question('What if I spend ₹1,200 more every week?')
    assert q['type'] == 'recurring_spend' and q['amount'] == Decimal('5200.00')


# --- narration guard ------------------------------------------------------------------

TEMPLATE = "Your spending is up 35% compared with your usual pattern: ₹13,500 so far this month vs about ₹10,000 by this point usually."
FACTS = {'month_to_date': 13500, 'usual_same_day': 10000, 'percent_increase': 35}


def test_faithful_rewording_is_accepted():
    assert narration_is_faithful("You've spent ₹13,500 so far — about 35% above your usual ₹10,000 by now.",
                                 TEMPLATE, FACTS)


def test_any_invented_number_rejects_the_rewording():
    assert not narration_is_faithful("You've spent ₹13,500, about ₹3,600 more than usual.", TEMPLATE, FACTS)
    assert not narration_is_faithful("You'll save ₹12,000 if you stop now.", TEMPLATE, FACTS)
    assert not narration_is_faithful('', TEMPLATE, FACTS)


class _StubAI:
    def __init__(self, text=None, raise_exc=False, scenario=None):
        self.text, self.raise_exc, self.scenario, self.calls = text, raise_exc, scenario, 0

    def narrate_insight(self, user_id, template, facts):
        self.calls += 1
        if self.raise_exc:
            raise RuntimeError('groq down')
        return {'success': self.text is not None, 'text': self.text}

    def classify_scenario(self, user_id, question):
        if self.raise_exc:
            raise RuntimeError('groq down')
        return {'success': self.scenario is not None, 'type': self.scenario}


def test_narrate_falls_back_to_the_template(monkeypatch):
    monkeypatch.setattr(fa, '_ai', lambda: _StubAI(raise_exc=True))
    assert narrate('u1', TEMPLATE, FACTS) == {'text': TEMPLATE, 'source': 'template'}
    monkeypatch.setattr(fa, '_ai', lambda: _StubAI(text='Spending is ₹99,999 higher!'))
    assert narrate('u1', TEMPLATE, FACTS)['source'] == 'template'
    monkeypatch.setattr(fa, '_ai', lambda: None)
    assert narrate('u1', TEMPLATE, FACTS)['source'] == 'template'
    monkeypatch.setattr(fa, '_ai', lambda: _StubAI(text='Heads up: ₹13,500 spent so far, 35% above usual.'))
    assert narrate('u1', TEMPLATE, FACTS) == {'text': 'Heads up: ₹13,500 spent so far, 35% above usual.',
                                              'source': 'ai'}


# --- what-if simulator ----------------------------------------------------------------

def test_phone_50000_is_affordable_with_a_healthy_balance():
    r = simulate(_inputs(120000), _goals_ctx(), {'type': 'one_time_purchase', 'amount': 50000, 'label': 'phone'})
    assert r['hypothetical'] is True and r['verdict'] == 'comfortable'
    assert r['cash_flow']['baseline']['before_payday'] == 91500.0
    assert r['cash_flow']['simulated']['before_payday'] == 41500.0
    assert r['bills_at_risk'] == []
    assert any('4.2 month(s) of your typical surplus' in x for x in r['reasons'])
    assert any('delayed by up to 5 month(s)' in x for x in r['reasons'])
    assert 'Nothing in your accounts' in r['disclaimer']


def test_phone_50000_is_tight_when_it_breaks_the_buffer():
    r = simulate(_inputs(85000), _goals_ctx(), {'type': 'one_time_purchase', 'amount': 50000})
    assert r['cash_flow']['simulated']['lowest_balance'] == 6500.0
    assert r['verdict'] == 'tight'


def test_laptop_purchase_that_would_leave_rent_unpaid_is_not_recommended():
    r = simulate(_inputs(60000), _goals_ctx(), {'type': 'one_time_purchase', 'amount': 45000, 'label': 'laptop'})
    assert r['verdict'] == 'not_recommended'
    assert r['bills_at_risk'] == [{'name': 'Suresh B', 'amount': 18000.0, 'date': '2026-12-20'}]
    assert any('may not be covered' in x for x in r['reasons'])


def test_unknown_balance_and_income_gives_unknown_not_a_guess():
    no_income = {'expected_amount': None, 'next_income_date': None, 'source': None}
    r = simulate(_inputs(None, income=no_income), _goals_ctx(capacity=None), {'type': 'one_time_purchase', 'amount': 50000})
    assert r['verdict'] == 'unknown' and r['confidence'] == 'low'


def test_extra_5000_every_month_delays_the_goal():
    r = simulate(_inputs(), _goals_ctx(capacity=12000), {'type': 'recurring_spend', 'amount': 5000})
    assert r['verdict'] == 'tight'
    g = r['goals_impact'][0]
    # needs ₹10,000/month; surplus 12,000 -> 7,000 leaves it 7,000/month: 10 months -> 15 months
    assert (g['monthly_before'], g['monthly_after'], g['months_change']) == (10000.0, 7000.0, 5)
    assert any('₹60,000 a year' in x for x in r['reasons'])
    assert r['cash_flow']['simulated']['before_payday'] < r['cash_flow']['baseline']['before_payday']


def test_saving_2000_more_reaches_the_goal_sooner():
    contribs = [('2026-09-15', 10000), ('2026-10-15', 10000), ('2026-11-15', 10000)]
    r = simulate(_inputs(), _goals_ctx(capacity=20000, pace_contribs=contribs),
                 {'type': 'increase_savings', 'amount': 2000})
    g = r['goals_impact'][0]
    assert g['months_change'] == -1                      # 70,000 left: 7 months -> 6 months
    assert r['verdict'] == 'comfortable'
    assert any('sooner' in x for x in r['reasons'])


def test_simulation_inputs_are_never_modified():
    inputs, ctx = _inputs(), _goals_ctx()
    snap = copy.deepcopy((inputs, ctx))
    simulate(inputs, ctx, {'type': 'one_time_purchase', 'amount': 50000})
    simulate(inputs, ctx, {'type': 'recurring_spend', 'amount': 5000})
    assert (inputs, ctx) == snap


def test_invalid_scenarios_are_rejected():
    for bad in ({'type': 'lottery', 'amount': 5}, {'type': 'one_time_purchase', 'amount': 0},
                {'type': 'one_time_purchase', 'amount': 5, 'date': TODAY - timedelta(days=1)}):
        with pytest.raises(ValueError):
            simulate(_inputs(), None, bad)


# --- full stack against the fake database: nothing is written ---------------------------

@pytest.fixture
def db(monkeypatch):
    fake = install_fake_db(monkeypatch)
    fake.tables['raw_transactions'] = _inputs()['rows'] + [
        tx(f'sal{m}', 60000, date(2026, m, 1), 'income', 'credit', key='salary') for m in (9, 10, 11, 12)]
    fake.tables['subscriptions'] = [{**RENT, 'user_id': 'u1'}]
    fake.tables['user_profiles'] = [{'id': 'u1', 'monthly_income': 60000, 'manual_balance': 120000,
                                     'manual_balance_at': TODAY.isoformat(), 'emergency_buffer': 10000,
                                     'alert_preferences': {}}]
    fake.tables['financial_goals'] = [{'id': 'g1', 'user_id': 'u1', 'name': 'Laptop', 'target_amount': 100000,
                                       'initial_amount': 0, 'priority': 1, 'start_date': '2026-12-01',
                                       'created_at': '2026-12-01', 'target_date': '2027-10-10', 'status': 'active'}]
    fake.tables['goal_contributions'] = []
    fake.tables['financial_alerts'] = []
    return fake


def test_simulations_and_questions_leave_every_table_untouched(db, monkeypatch):
    monkeypatch.setattr(fa, '_ai', lambda: None)
    def content():  # the fake creates an empty list when a table is first read; that's not a write
        return {k: v for k, v in db.tables.items() if v}
    before = copy.deepcopy(content())
    r1 = FinancialAgent.simulate('u1', {'type': 'one_time_purchase', 'amount': 50000}, TODAY)
    r2 = FinancialAgent.ask('u1', 'What happens if I spend an additional ₹5,000 every month?', TODAY)
    r3 = FinancialAgent.ask('u1', 'What if I increase my monthly savings by ₹2,000?', TODAY)
    assert content() == before
    assert r1['cash_flow']['baseline']['mode'] == 'balance'
    assert r2['understood'] and r2['scenario']['type'] == 'recurring_spend' and r2['understood_by'] == 'rules'
    assert r3['scenario'] == {'type': 'increase_savings', 'amount': 2000.0, 'label': None, 'date': None}


def test_ai_failure_during_ask_falls_back_to_rules(db, monkeypatch):
    monkeypatch.setattr(fa, '_ai', lambda: _StubAI(raise_exc=True))
    r = FinancialAgent.ask('u1', 'Can I afford a ₹50,000 phone this month?', TODAY)
    assert r['understood'] and r['understood_by'] == 'rules' and r['verdict'] == 'comfortable'


def test_insights_are_stored_once_narrated_once_and_respect_dismissal(db, monkeypatch):
    # make spending this month clearly higher than usual, and two bills due within a week
    db.tables['raw_transactions'] += [tx(f'big{d}', 2500, date(2026, 12, d), 'shopping', key='amazon')
                                      for d in range(1, 10)]
    db.tables['subscriptions'].append({'id': 's-net', 'user_id': 'u1', 'merchant': 'netflix', 'merchant_key': 'netflix',
                                       'estimated_amount': 649, 'interval_type': 'monthly', 'confidence': 0.95,
                                       'user_status': 'confirmed', 'kind': 'subscription', 'is_cancelled': False,
                                       'last_seen': '2026-11-14', 'next_expected_date': '2026-12-14'})
    db.tables['subscriptions'][0]['next_expected_date'] = '2026-12-15'
    stub = _StubAI(text='A friendly rewording with no numbers.')
    monkeypatch.setattr(fa, '_ai', lambda: stub)

    first = FinancialAgent.insights('u1', TODAY)
    types = {i['type'] for i in first['insights']}
    assert {'spending_up', 'upcoming_payments'} <= types
    assert stub.calls == len([i for i in first['insights'] if i['kind'] == 'insight'])
    assert all(i['text_source'] == 'ai' for i in first['insights'] if i['kind'] == 'insight')

    second = FinancialAgent.insights('u1', TODAY)
    assert stub.calls == len([i for i in first['insights'] if i['kind'] == 'insight'])  # cached, no new AI calls
    keys = [a['dedupe_key'] for a in db.tables['financial_alerts']]
    assert len(keys) == len(set(keys))

    up = next(i for i in second['insights'] if i['type'] == 'spending_up')
    from backend.services.financial_anomalies import FinancialAlerts
    FinancialAlerts.set_status('u1', up['id'], 'dismissed')
    third = FinancialAgent.insights('u1', TODAY)
    assert 'spending_up' not in {i['type'] for i in third['insights']}


# --- pure insight rules ----------------------------------------------------------------

def _pace(mtd, usual, cats=None):
    return {'months_with_data': 3, 'total': {'mtd': mtd, 'usual_same_day': usual},
            'categories': cats or {'shopping': {'mtd': mtd - (usual or 0) + 1000, 'usual_same_day': 1000}}}


def test_spending_increase_insight():
    out = build_insights(TODAY, {'upcoming_bills': []}, _pace(13500, 10000), None, 0)
    assert [i['type'] for i in out] == ['spending_up']
    assert 'up 35%' in out[0]['text'] and 'Shopping' in out[0]['text']
    assert build_insights(date(2026, 12, 3), {'upcoming_bills': []}, _pace(13500, 10000), None, 0) == []
    assert build_insights(TODAY, {'upcoming_bills': []}, _pace(10500, 10000), None, 0) == []


def test_multiple_upcoming_payments_insight_relates_them_to_the_balance():
    bills = [{'name': 'Rent', 'amount': 18000, 'due_date': '2026-12-12'},
             {'name': 'Netflix', 'amount': 649, 'due_date': '2026-12-15'},
             {'name': 'Gym', 'amount': 1500, 'due_date': '2026-12-30'}]
    out = build_insights(TODAY, {'upcoming_bills': bills, 'starting_balance': {'amount': 40000}, 'status': 'ok'},
                         _pace(0, None), None, 0)
    i = next(x for x in out if x['type'] == 'upcoming_payments')
    assert i['facts']['count'] == 2 and i['facts']['total'] == 18649
    assert i['severity'] == 'medium' and '47% of your current balance' in i['text']


def test_goal_insight_suggests_a_spending_cut_with_months_saved():
    ctx = _goals_ctx(capacity=5000)
    ctx['category_cuts'] = [{'category': 'shopping', 'amount': 3000.0}]
    out = build_insights(TODAY, {'upcoming_bills': []}, _pace(0, None), ctx, 0)
    g = next(x for x in out if x['type'] == 'goal_behind')
    assert 'month(s) sooner' in g['text'] and g['facts']['cut_category'] == 'shopping'


def test_unread_anomalies_insight():
    out = build_insights(TODAY, {'upcoming_bills': []}, _pace(0, None), None, 2)
    assert out[0]['type'] == 'anomalies_pending' and 'may be fine' in out[0]['text']
