from datetime import date, timedelta
from decimal import Decimal

import pytest

from backend.services import goals_planner as gp
from backend.services.goals_planner import (
    GoalError, GoalNotFound, GoalsPlanner, allocate_capacity, goal_progress, months_remaining,
    required_monthly, savings_capacity, suggest_adjustments,
)
from tests.intel_helpers import install_fake_db, tx

TODAY = date(2026, 12, 8)


def _goal(**kw):
    g = {'id': 'g1', 'user_id': 'u1', 'name': 'Laptop', 'target_amount': 100000, 'initial_amount': 0,
         'start_date': TODAY.isoformat(), 'created_at': f'{TODAY.isoformat()}T09:00:00+00:00',
         'target_date': '2027-10-08', 'priority': 3, 'status': 'active', 'linked_roundup_goal_id': None}
    g.update(kw)
    return g


# --- the core arithmetic -------------------------------------------------------

def test_laptop_100000_in_10_months_needs_10000_a_month():
    assert months_remaining(TODAY, date(2027, 10, 8)) == 10
    assert required_monthly(Decimal('100000'), 10) == Decimal('10000.00')
    p = goal_progress(_goal(), [], [], TODAY)
    assert p['required_monthly'] == 10000.0 and p['months_left'] == 10 and p['remaining'] == 100000.0


def test_partial_month_counts_as_a_saving_month_and_rounding_is_up():
    assert months_remaining(TODAY, date(2027, 10, 20)) == 11
    assert months_remaining(TODAY, date(2026, 12, 20)) == 1
    assert months_remaining(TODAY, TODAY) == 0
    assert required_monthly(Decimal('100000'), 3) == Decimal('33333.34')  # never short by a paisa
    assert required_monthly(Decimal('0'), 3) == Decimal('0')
    assert required_monthly(Decimal('5000'), 0) is None                  # overdue


def test_month_end_deadlines():
    assert months_remaining(date(2027, 1, 31), date(2027, 2, 28)) == 1
    assert months_remaining(date(2028, 1, 31), date(2028, 2, 29)) == 1


def test_progress_counts_initial_contributions_and_withdrawals():
    contribs = [{'goal_id': 'g1', 'amount': 5000, 'contributed_on': '2026-12-01'},
                {'goal_id': 'g1', 'amount': -2000, 'contributed_on': '2026-12-02'},
                {'goal_id': 'other', 'amount': 9999, 'contributed_on': '2026-12-02'}]
    p = goal_progress(_goal(initial_amount=10000), contribs, [], TODAY)
    assert p['saved'] == 13000.0
    assert p['saved_breakdown'] == {'initial': 10000.0, 'contributions': 3000.0, 'linked_roundups': 0.0}
    assert p['remaining'] == 87000.0
    assert p['required_monthly'] == 8700.0


def test_linked_roundups_count_only_confirmed_transfers_after_goal_creation():
    transfers = [
        {'goal_id': 'rg', 'amount': 300, 'status': 'confirmed', 'confirmed_at': '2026-12-10T10:00:00+00:00'},
        {'goal_id': 'rg', 'amount': 700, 'status': 'confirmed', 'confirmed_at': '2026-11-01T10:00:00+00:00'},  # before
        {'goal_id': 'rg', 'amount': 400, 'status': 'pending', 'confirmed_at': None},
        {'goal_id': 'other-rg', 'amount': 900, 'status': 'confirmed', 'confirmed_at': '2026-12-10T10:00:00+00:00'},
    ]
    p = goal_progress(_goal(linked_roundup_goal_id='rg'), [], transfers, date(2026, 12, 20))
    assert p['saved_breakdown']['linked_roundups'] == 300.0
    unlinked = goal_progress(_goal(), [], transfers, date(2026, 12, 20))
    assert unlinked['saved'] == 0.0


def test_status_achieved_overdue_behind_on_track():
    assert goal_progress(_goal(initial_amount=100000), [], [], TODAY)['status'] == 'achieved'
    assert goal_progress(_goal(target_date='2026-12-01'), [], [], TODAY)['status'] == 'overdue'
    behind = _goal(start_date='2026-06-08', created_at='2026-06-08', target_date='2027-06-08', target_amount=120000)
    p = goal_progress(behind, [], [], TODAY)
    assert p['status'] == 'behind' and p['required_monthly'] == 20000.0
    assert p['pace_monthly'] == 0.0 and p['projected_completion'] is None
    assert goal_progress(_goal(), [], [], TODAY)['status'] == 'on_track'


def test_pace_and_projected_completion():
    g = _goal(start_date='2026-09-08', created_at='2026-09-08', target_date='2027-09-08', target_amount=120000)
    contribs = [{'goal_id': 'g1', 'amount': 10000, 'contributed_on': d}
                for d in ('2026-09-10', '2026-10-10', '2026-11-10')]
    p = goal_progress(g, contribs, [], TODAY)
    assert 9500 < p['pace_monthly'] < 10500
    assert p['projected_completion'] == '2027-09-08'  # 90000 left at ~₹10,035/month -> 9 months


# --- capacity & suggestions -----------------------------------------------------

def _months_of_rows(spends, salary=60000):
    rows = []
    for i, spend in enumerate(spends, start=1):
        d = date(2026, 12 - i, 1)
        rows.append(tx(f's{i}', salary, d, 'income', 'credit', key='salary'))
        rows.append(tx(f'x{i}', spend, d + timedelta(days=5), 'shopping'))
    return rows


def test_savings_capacity_is_the_median_monthly_surplus():
    cap = savings_capacity(_months_of_rows([40000, 45000, 50000]), set(), TODAY)
    assert cap['monthly'] == 15000.0 and len(cap['months']) == 3 and cap['kind'] == 'predicted'


def test_savings_capacity_needs_two_months_and_can_fall_back_to_profile_income():
    assert savings_capacity(_months_of_rows([40000]), set(), TODAY) is None
    rows = [tx('a', 30000, date(2026, 11, 5), 'shopping'), tx('b', 35000, date(2026, 10, 5), 'shopping')]
    assert savings_capacity(rows, set(), TODAY) is None
    cap = savings_capacity(rows, set(), TODAY, profile_income=50000)
    assert cap['monthly'] == 17500.0 and cap['months'][0]['basis'] == 'profile_income'


def test_unrealistic_plan_gets_revised_deadline_amount_and_target():
    g = _goal(start_date='2026-06-08', created_at='2026-06-08', target_date='2027-06-08', target_amount=120000)
    p = goal_progress(g, [], [], TODAY)
    adj = suggest_adjustments(g, p, 5000.0, {'category_cuts': [{'category': 'shopping', 'amount': 3000.0}]}, TODAY)
    assert adj['realistic'] is False and len(adj['reasons']) == 2
    by = {s['type']: s for s in adj['suggestions']}
    assert by['extend_deadline']['apply'] == {'target_date': '2028-12-08'}      # 120000 / 5000 = 24 months
    assert by['increase_monthly']['monthly_amount'] == 20000.0 and by['increase_monthly']['feasible'] is False
    assert by['reduce_target']['apply'] == {'target_amount': 30000.0}           # 6 months x 5000
    assert '9 month(s) sooner' in by['reduce_category']['detail']                # 24 -> 15 months
    assert all(s['kind'] == 'suggestion' for s in adj['suggestions'])


def test_realistic_plan_gets_no_suggestions():
    p = goal_progress(_goal(), [], [], TODAY)
    adj = suggest_adjustments(_goal(), p, 15000.0, {'category_cuts': []}, TODAY)
    assert adj == {'realistic': True, 'reasons': [], 'suggestions': [], 'sustainable_monthly': 15000.0}


def test_capacity_is_shared_by_priority():
    a = {'id': 'a', 'priority': 1, 'created_at': '1', 'progress': {'required_monthly': 10000}}
    b = {'id': 'b', 'priority': 2, 'created_at': '0', 'progress': {'required_monthly': 8000}}
    assert allocate_capacity([b, a], 15000) == {'a': 15000.0, 'b': 5000.0}
    assert allocate_capacity([a], None) == {'a': None}


# --- service: storage, idempotency, isolation ------------------------------------

@pytest.fixture
def db(monkeypatch):
    fake = install_fake_db(monkeypatch)
    fake.tables['user_profiles'] = [{'id': 'u1', 'monthly_income': 60000}, {'id': 'u2'}]
    return fake


def _create(user='u1', **kw):
    data = {'name': 'Laptop', 'target_amount': 100000, 'target_date': date(2027, 10, 8), 'priority': 3, **kw}
    return GoalsPlanner.create_goal(user, data, today=TODAY)


def test_create_and_list_goal(db):
    g = _create()
    assert g['progress']['required_monthly'] == 10000.0 and g['status'] == 'active'
    listed = GoalsPlanner.list_goals('u1', today=TODAY)
    assert listed['summary'] == {'active_goals': 1, 'total_target': 100000.0, 'total_saved': 0.0,
                                 'total_required_monthly': 10000.0}
    assert GoalsPlanner.list_goals('u2', today=TODAY)['goals'] == []


def test_contribution_is_idempotent_per_request_id(db):
    g = _create()
    first = GoalsPlanner.add_contribution('u1', g['id'], 5000, client_request_id='req-12345', today=TODAY)
    again = GoalsPlanner.add_contribution('u1', g['id'], 5000, client_request_id='req-12345', today=TODAY)
    assert first['duplicate'] is False and again['duplicate'] is True
    assert len(db.tables['goal_contributions']) == 1
    assert again['goal']['progress']['saved'] == 5000.0


def test_withdrawal_cannot_exceed_saved_and_future_dates_are_refused(db):
    g = _create()
    GoalsPlanner.add_contribution('u1', g['id'], 3000, today=TODAY)
    with pytest.raises(GoalError):
        GoalsPlanner.add_contribution('u1', g['id'], -3000.01, today=TODAY)
    with pytest.raises(GoalError):
        GoalsPlanner.add_contribution('u1', g['id'], 100, contributed_on=TODAY + timedelta(days=1), today=TODAY)
    res = GoalsPlanner.add_contribution('u1', g['id'], -3000, today=TODAY)
    assert res['goal']['progress']['saved'] == 0.0


def test_goal_is_marked_achieved_and_reopened_on_withdrawal(db):
    g = _create(target_amount=10000)
    res = GoalsPlanner.add_contribution('u1', g['id'], 10000, today=TODAY)
    assert res['goal']['status'] == 'achieved'
    res = GoalsPlanner.add_contribution('u1', g['id'], -1, today=TODAY)
    assert res['goal']['status'] == 'active'


def test_other_users_cannot_see_or_change_a_goal(db):
    g = _create()
    with pytest.raises(GoalNotFound):
        GoalsPlanner.get_goal('u2', g['id'], TODAY)
    with pytest.raises(GoalNotFound):
        GoalsPlanner.add_contribution('u2', g['id'], 100, today=TODAY)
    with pytest.raises(GoalNotFound):
        GoalsPlanner.update_goal('u2', g['id'], {'target_amount': 1}, TODAY)
    with pytest.raises(GoalNotFound):
        GoalsPlanner.archive_goal('u2', g['id'])
    c = GoalsPlanner.add_contribution('u1', g['id'], 100, today=TODAY)['contribution']
    with pytest.raises(GoalNotFound):
        GoalsPlanner.delete_contribution('u2', g['id'], c['id'], TODAY)
    assert db.tables['financial_goals'][0]['target_amount'] == 100000.0


def test_linking_someone_elses_roundup_goal_is_refused(db):
    db.tables['savings_goals'] = [{'id': 'rg-u2', 'user_id': 'u2', 'is_active': True}]
    with pytest.raises(GoalError):
        _create(linked_roundup_goal_id='rg-u2')


def test_archive_hides_goal_but_keeps_history(db):
    g = _create()
    GoalsPlanner.add_contribution('u1', g['id'], 500, today=TODAY)
    GoalsPlanner.archive_goal('u1', g['id'])
    assert GoalsPlanner.list_goals('u1', today=TODAY)['goals'] == []
    assert len(GoalsPlanner.list_goals('u1', include_archived=True, today=TODAY)['goals']) == 1
    assert len(db.tables['goal_contributions']) == 1
    with pytest.raises(GoalError):
        GoalsPlanner.add_contribution('u1', g['id'], 500, today=TODAY)


def test_plan_endpoint_logic_uses_real_history(db, monkeypatch):
    g = _create(target_amount=200000, target_date=date(2027, 4, 8))  # needs 50,000/month
    db.tables['raw_transactions'] = [{**r, 'user_id': 'u1'} for r in _months_of_rows([40000, 45000, 50000])]
    plan = GoalsPlanner.plan('u1', g['id'], TODAY)
    assert plan['capacity']['monthly'] == 15000.0
    assert plan['realistic'] is False
    assert {s['type'] for s in plan['suggestions']} >= {'extend_deadline', 'increase_monthly'}
    assert 'not guarantees' in plan['disclaimer']
    # nothing was applied automatically
    assert db.tables['financial_goals'][0]['target_date'] == '2027-04-08'


def test_one_off_purchase_is_not_suggested_as_a_monthly_cut():
    today = date(2026, 12, 15)
    rows = []
    for m in (9, 10, 11):
        rows += [tx(f'f{m}-{d}', 200, date(2026, m, d), 'food', key='swiggy') for d in range(1, 29)]
        rows += [tx(f's{m}-{d}', 100, date(2026, m, d), 'shopping', key='amazon') for d in range(1, 29)]
    rows += [tx(f'f12-{d}', 500, date(2026, 12, d), 'food', key='swiggy') for d in range(1, 16)]
    rows += [tx(f's12-{d}', 100, date(2026, 12, d), 'shopping', key='amazon') for d in range(1, 16)]
    rows.append(tx('laptop', 45000, date(2026, 12, 10), 'shopping', key='croma'))
    cuts = gp.category_cuts(rows, set(), today)
    assert [c['category'] for c in cuts] == ['food']
    assert cuts[0]['amount'] == 4500.0  # 15 x 500 now vs 15 x 200 usually

