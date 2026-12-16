from datetime import date

from backend.services.roundup_service import (
    RoundUpService, in_pause, match_transfer, plan_roundups, transfer_block_reason,
)

GOAL = {'id': 'g1', 'roundup_level': 10}


def _tx(id, amount, day, month=12, **extra):
    return {'id': id, 'amount': amount, 'transaction_date': f'2026-{month:02d}-{day:02d}',
            'direction': 'debit', 'raw_text': id, **extra}


def test_calculate_roundup():
    assert RoundUpService.calculate_roundup(47.0, 10)['roundup_saved'] == 3.0
    assert RoundUpService.calculate_roundup(120.0, 50)['roundup_saved'] == 30.0
    assert RoundUpService.calculate_roundup(500.0, 100)['roundup_saved'] == 0
    assert RoundUpService.calculate_roundup(10.10, 10)['roundup_saved'] == 9.9
    assert RoundUpService.calculate_roundup(47.0, 3)['level'] == 10  # out-of-range level -> 10


def test_exclusions_and_idempotency():
    txs = [
        _tx('a', 47, 1),
        _tx('b', 47, 2, direction='credit'),
        _tx('c', 15003, 3, merchant_key='card_payment'),
        _tx('d', 47, 4),                                       # reconciled savings transfer
        _tx('e', 47, 5, duplicate_of='a', review_status='pending'),
        _tx('f', 47, 6),                                       # already processed
    ]
    rows = plan_roundups(txs, GOAL, processed_ids={'f'}, excluded_ids={'d'}, month_saved={})
    assert [r['transaction_id'] for r in rows] == ['a']
    # running again with 'a' processed produces nothing: no double round-up
    assert plan_roundups(txs, GOAL, {'a', 'f'}, {'d'}, {}) == []


def test_exact_amounts_recorded_as_skipped():
    rows = plan_roundups([_tx('a', 50, 1)], GOAL, set(), set(), {})
    assert rows[0]['status'] == 'skipped' and rows[0]['skip_reason'] == 'exact_amount'


def test_pause_windows_by_transaction_date():
    windows = [{'from': '2026-12-05', 'to': '2026-12-08'}, {'from': '2026-12-20', 'to': None}]
    assert not in_pause(date(2026, 12, 4), windows)
    assert in_pause(date(2026, 12, 5), windows)
    assert not in_pause(date(2026, 12, 8), windows)   # resume day is active again
    assert in_pause(date(2027, 1, 3), windows)        # still paused
    goal = {**GOAL, 'pause_windows': windows}
    rows = plan_roundups([_tx('a', 47, 6), _tx('b', 47, 9)], goal, set(), set(), {})
    assert [(r['transaction_id'], r['status'], r['skip_reason']) for r in rows] == [
        ('a', 'skipped', 'paused'), ('b', 'saved', None)]


def test_monthly_cap_trims_then_skips_and_resets_next_month():
    goal = {**GOAL, 'max_monthly_roundup': 10}
    month_saved = {'2026-11': 10.0}
    txs = [_tx('a', 41, 1), _tx('b', 41, 2), _tx('c', 41, 3), _tx('d', 41, 1, month=11), _tx('e', 41, 1, month=1)]
    txs[-1]['transaction_date'] = '2027-01-01'
    rows = {r['transaction_id']: r for r in plan_roundups(txs, goal, set(), set(), month_saved)}
    assert rows['d']['skip_reason'] == 'monthly_cap'                                  # Nov already at cap
    assert (rows['a']['roundup_saved'], rows['b']['roundup_saved']) == (9.0, 1.0)    # 9 + trimmed to 1
    assert rows['b']['skip_reason'] == 'partially_capped' and rows['b']['rounded_amount'] == 42.0
    assert rows['c']['status'] == 'skipped' and rows['c']['skip_reason'] == 'monthly_cap'
    assert rows['e']['roundup_saved'] == 9.0                                          # new month
    assert month_saved == {'2026-11': 10.0, '2026-12': 10.0, '2027-01': 9.0}


def test_transfer_guards():
    goal = {'min_transfer_amount': 100, 'low_balance_threshold': 1000}
    assert transfer_block_reason(0, goal, None)['code'] == 'nothing_to_transfer'
    assert transfer_block_reason(80, goal, None)['code'] == 'below_minimum'
    assert transfer_block_reason(150, goal, {'amount': 1100})['code'] == 'low_balance'
    assert transfer_block_reason(150, goal, {'amount': 1150}) is None   # exactly at the floor is ok
    assert transfer_block_reason(150, goal, None) is None               # unknown balance: allowed, flagged by caller
    assert transfer_block_reason(5, {}, None) is None                   # nothing configured


def test_settings_validation():
    v = RoundUpService.validate_settings
    assert v({}, {'min_transfer_amount': 100, 'max_monthly_roundup': 50}) is not None
    assert v({}, {'reminder_enabled': True}) is not None
    assert v({}, {'reminder_weekday': 7}) is not None
    assert v({}, {'low_balance_threshold': -1}) is not None
    assert v({'min_transfer_amount': 50}, {'max_monthly_roundup': 500, 'reminder_enabled': True,
                                           'reminder_weekday': 6}) is None


def test_transfer_reconciliation_matching():
    transfers = [{'id': 't1', 'amount': 245.5, 'created_at': '2026-12-08T10:00:00+00:00', 'status': 'pending'}]
    to_savings = {'id': 'x', 'direction': 'debit', 'amount': 245.5, 'transaction_date': '2026-12-09',
                  'vpa': 'me.savings@okhdfc'}
    hit = match_transfer(to_savings, transfers, 'Me.Savings@okhdfc')
    assert hit['transfer']['id'] == 't1' and hit['strong']
    other_payee = {**to_savings, 'vpa': 'shop@ybl'}
    assert match_transfer(other_payee, transfers, 'me.savings@okhdfc')['strong'] is False  # suggestion only
    assert match_transfer({**to_savings, 'amount': 245.0}, transfers, 'me.savings@okhdfc') is None
    assert match_transfer({**to_savings, 'transaction_date': '2026-12-15'}, transfers, 'me.savings@okhdfc') is None
    assert match_transfer({**to_savings, 'direction': 'credit'}, transfers, 'me.savings@okhdfc') is None
    done = [{**transfers[0], 'reconciled_transaction_id': 'y'}]
    assert match_transfer(to_savings, done, 'me.savings@okhdfc') is None


def test_process_all_twice_never_double_counts(monkeypatch):
    from tests.fake_supabase import FakeSupabase
    from backend.services import roundup_service as rs, budget_coach as bc
    db = FakeSupabase()
    monkeypatch.setattr(rs, 'supabase', db)
    monkeypatch.setattr(bc, 'supabase', db)
    db.tables['savings_goals'] = [{'id': 'g1', 'user_id': 'u', 'is_active': True, 'roundup_level': 10,
                                   'goal_amount': 1000, 'current_amount': 0, 'max_monthly_roundup': 12}]
    db.tables['raw_transactions'] = [
        {'id': f't{i}', 'user_id': 'u', 'amount': a, 'direction': d, 'raw_text': 'x',
         'merchant_key': k, 'transaction_date': f'2026-12-0{i}'}
        for i, (a, d, k) in enumerate([(47, 'debit', 'swiggy'), (95, 'debit', 'uber'),
                                       (5000, 'debit', 'card_payment'), (33, 'credit', None),
                                       (21, 'debit', 'zomato')], start=1)
    ]
    db.tables['savings_transfers'] = []

    # maybe_single() isn't in the fake; hand back the active goal directly
    monkeypatch.setattr(rs.RoundUpService, 'get_or_create_goal',
                        staticmethod(lambda uid: db.tables['savings_goals'][0]))

    first = RoundUpService.process_all_transactions('u')
    assert first['success'] and first['total_saved'] == 12.0          # 3 + 5 + (9 capped to 4)
    assert first['skipped'] == {}
    second = RoundUpService.process_all_transactions('u')
    assert second['transactions_processed'] == 0 and second['total_saved'] == 0
    saved = [r for r in db.tables['roundups'] if r['status'] == 'saved']
    assert sorted(r['transaction_id'] for r in saved) == ['t1', 't2', 't5']
    assert len(db.tables['roundups']) == 3                              # card payment & credit never recorded


def test_roundup_reads_page_past_1000_rows(monkeypatch):
    from tests.fake_supabase import FakeSupabase
    from backend.services import roundup_service as rs
    db = FakeSupabase()
    monkeypatch.setattr(rs, 'supabase', db)
    db.tables['roundups'] = [
        {'id': f'{i:05d}', 'user_id': 'u', 'roundup_saved': 1.0, 'status': 'saved', 'transfer_id': None,
         'transaction_id': f't{i}', 'transaction_date': '2026-12-01'} for i in range(2500)
    ] + [{'id': 'x', 'user_id': 'other', 'roundup_saved': 99.0, 'status': 'saved', 'transfer_id': None}]
    assert RoundUpService._unsent_total('u') == 2500.0
    assert RoundUpService._month_saved('u') == {'2026-12': 2500.0}
    assert len(RoundUpService._roundup_rows('u', 'transaction_id')) == 2500


# ------------------------------------------------------------
# Flexible intervals
# ------------------------------------------------------------
from fastapi.testclient import TestClient  # noqa: E402

from backend.services.roundup_service import refund_reversals, refunded_totals  # noqa: E402


def test_spec_examples_at_50_and_custom_levels():
    calc = RoundUpService.calculate_roundup
    assert calc(123, 50)['roundup_saved'] == 27.0 and calc(123, 50)['rounded_amount'] == 150.0
    assert calc(176, 50)['roundup_saved'] == 24.0
    assert calc(250, 50)['roundup_saved'] == 0
    assert calc(123, 25) == {'original_amount': 123.0, 'rounded_amount': 125.0, 'roundup_saved': 2.0, 'level': 25}
    assert calc(47, 7)['level'] == 7                      # any whole rupee in range is valid now
    assert calc(1, 1000)['roundup_saved'] == 999.0
    assert calc(47.0, 3)['level'] == 10 and calc(47.0, 1001)['level'] == 10   # out of range -> 10


def test_is_valid_level_bounds():
    ok = RoundUpService.is_valid_level
    assert [ok(v) for v in (4, 5, 10, 25, 1000, 1001)] == [False, True, True, True, True, False]
    assert not ok(12.5) and not ok('50') and not ok(None) and not ok(True)


def test_plan_uses_goal_interval():
    rows = plan_roundups([_tx('a', 123, 1), _tx('b', 250, 2)], {**GOAL, 'roundup_level': 50}, set(), set(), {})
    assert [(r['roundup_saved'], r['status']) for r in rows] == [(27.0, 'saved'), (0, 'skipped')]


def test_refunded_purchases_are_skipped_partial_refunds_are_not():
    refunded = refunded_totals([
        {'refund_of': 'a', 'amount': 47, 'direction': 'credit'},
        {'refund_of': 'b', 'amount': 20, 'direction': 'credit'},
        {'refund_of': 'c', 'amount': 30, 'direction': 'credit'},
        {'refund_of': 'c', 'amount': 17, 'direction': 'credit'},    # two partials = full
        {'refund_of': None, 'amount': 99, 'direction': 'credit'},
    ])
    assert refunded == {'a': 47.0, 'b': 20.0, 'c': 47.0}
    rows = plan_roundups([_tx('a', 47, 1), _tx('b', 47, 2), _tx('c', 47, 3)], GOAL, set(), set(), {}, refunded)
    assert [(r['transaction_id'], r['status'], r['skip_reason'], r['roundup_saved']) for r in rows] == [
        ('a', 'skipped', 'refunded', 0), ('b', 'saved', None, 3.0), ('c', 'skipped', 'refunded', 0)]


def test_refund_reversals_never_touch_reserved_money():
    rows = [
        {'id': 'r1', 'transaction_id': 'a', 'status': 'saved', 'transfer_id': None, 'original_amount': 47},
        {'id': 'r2', 'transaction_id': 'b', 'status': 'saved', 'transfer_id': 'T1', 'original_amount': 47},
        {'id': 'r3', 'transaction_id': 'c', 'status': 'saved', 'transfer_id': None, 'original_amount': 47},
        {'id': 'r4', 'transaction_id': 'd', 'status': 'skipped', 'transfer_id': None, 'original_amount': 50},
        {'id': 'r5', 'transaction_id': None, 'status': 'saved', 'transfer_id': None, 'original_amount': 47},
    ]
    assert refund_reversals(rows, {'a': 47, 'b': 47, 'c': 10, 'd': 50}) == ['r1']


def _roundup_db(monkeypatch, goal_extra=None, txs=()):
    from tests.fake_supabase import FakeSupabase
    from backend.services import roundup_service as rs, budget_coach as bc
    db = FakeSupabase()
    monkeypatch.setattr(rs, 'supabase', db)
    monkeypatch.setattr(bc, 'supabase', db)
    db.tables['savings_goals'] = [{'id': 'g1', 'user_id': 'u', 'is_active': True, 'roundup_level': 10,
                                   'goal_amount': 1000, 'current_amount': 0, **(goal_extra or {})}]
    db.tables['raw_transactions'] = [{'user_id': 'u', 'raw_text': 'x', 'merchant_key': 'shop', **t} for t in txs]
    db.tables['savings_transfers'] = []
    monkeypatch.setattr(rs.RoundUpService, 'get_or_create_goal',
                        staticmethod(lambda uid: next((g for g in db.tables['savings_goals'] if g['is_active']), None)))
    return db


def test_process_all_reverses_refunds_and_reuses_freed_cap(monkeypatch):
    db = _roundup_db(monkeypatch, {'max_monthly_roundup': 5}, [
        {'id': 't1', 'amount': 47, 'direction': 'debit', 'transaction_date': '2026-12-01'},
        {'id': 't2', 'amount': 46, 'direction': 'debit', 'transaction_date': '2026-12-02'},
    ])
    first = RoundUpService.process_all_transactions('u')
    assert first['total_saved'] == 5.0                    # 3 + (4 capped to 2)
    # t1 is refunded in full, and a new purchase arrives
    db.tables['raw_transactions'] += [
        {'id': 'r1', 'user_id': 'u', 'amount': 47, 'direction': 'credit', 'refund_of': 't1',
         'transaction_date': '2026-12-03'},
        {'id': 't3', 'user_id': 'u', 'amount': 41, 'direction': 'debit', 'merchant_key': 'shop',
         'raw_text': 'x', 'transaction_date': '2026-12-04'},
    ]
    second = RoundUpService.process_all_transactions('u')
    assert second['reversed'] == 1
    by_tx = {r['transaction_id']: r for r in db.tables['roundups']}
    assert (by_tx['t1']['status'], by_tx['t1']['skip_reason'], by_tx['t1']['roundup_saved']) == ('skipped', 'refunded', 0)
    assert by_tx['t3']['roundup_saved'] == 3.0           # the ₹3 freed by the refund is used again
    third = RoundUpService.process_all_transactions('u')
    assert third['reversed'] == 0 and third['transactions_processed'] == 0


def test_interval_change_applies_to_new_transactions_only(monkeypatch):
    db = _roundup_db(monkeypatch, txs=[{'id': 't1', 'amount': 123, 'direction': 'debit',
                                        'transaction_date': '2026-12-01'}])
    RoundUpService.process_all_transactions('u')
    db.tables['savings_goals'][0]['roundup_level'] = 50
    db.tables['raw_transactions'].append({'id': 't2', 'user_id': 'u', 'amount': 176, 'direction': 'debit',
                                          'merchant_key': 'shop', 'raw_text': 'x', 'transaction_date': '2026-12-02'})
    RoundUpService.process_all_transactions('u')
    by_tx = {r['transaction_id']: r['roundup_saved'] for r in db.tables['roundups']}
    assert by_tx == {'t1': 7.0, 't2': 24.0}


def test_goal_routes_accept_custom_intervals(monkeypatch):
    from backend.main import app
    from backend.middleware.auth_middleware import get_current_user
    db = _roundup_db(monkeypatch)
    db.tables['savings_goals'] = []
    app.dependency_overrides[get_current_user] = lambda: {'id': 'u'}
    try:
        c = TestClient(app)
        for level in (3, 2000):
            assert c.post('/savings/goal', json={'goal_name': 'x', 'goal_amount': 100,
                                                 'roundup_level': level}).status_code == 400
        assert c.post('/savings/goal', json={'goal_name': 'x', 'goal_amount': 100, 'roundup_level': 12.5}).status_code == 422
        assert c.post('/savings/goal', json={'goal_name': 'x', 'goal_amount': 100, 'roundup_level': 25}).status_code == 200
        assert db.tables['savings_goals'][-1]['roundup_level'] == 25
        assert c.put('/savings/goal', json={'roundup_level': 1001}).status_code == 400
        assert c.put('/savings/goal', json={'roundup_level': 75}).status_code == 200
        assert db.tables['savings_goals'][-1]['roundup_level'] == 75
        assert c.get('/savings/calculate/123?level=50').json()['roundup_saved'] == 27.0
        assert c.get('/savings/calculate/123?level=4').status_code == 400
    finally:
        app.dependency_overrides.clear()


def test_bulk_delete_drops_only_unsent_roundups(monkeypatch):
    from tests.fake_supabase import FakeSupabase
    from backend.main import app
    from backend.middleware.auth_middleware import get_current_user
    from backend.routes import transactions as tr
    db = FakeSupabase()
    monkeypatch.setattr(tr, 'supabase', db)
    db.tables['raw_transactions'] = [
        {'id': 't1', 'user_id': 'u', 'source': 'csv'}, {'id': 't2', 'user_id': 'u', 'source': 'csv'},
        {'id': 't3', 'user_id': 'u', 'source': 'sms'}, {'id': 'o1', 'user_id': 'other', 'source': 'csv'},
    ]
    db.tables['roundups'] = [
        {'id': 'r1', 'user_id': 'u', 'transaction_id': 't1', 'transfer_id': None},
        {'id': 'r2', 'user_id': 'u', 'transaction_id': 't2', 'transfer_id': 'T1'},   # already transferred
        {'id': 'r3', 'user_id': 'u', 'transaction_id': 't3', 'transfer_id': None},   # other source
        {'id': 'r4', 'user_id': 'u', 'transaction_id': None, 'transfer_id': None},   # manual round-up
        {'id': 'r5', 'user_id': 'other', 'transaction_id': 'o1', 'transfer_id': None},
    ]
    app.dependency_overrides[get_current_user] = lambda: {'id': 'u'}
    try:
        assert TestClient(app).delete('/transactions/?source=csv').json() == {'deleted': 2}
    finally:
        app.dependency_overrides.clear()
    assert sorted(r['id'] for r in db.tables['roundups']) == ['r2', 'r3', 'r4', 'r5']
