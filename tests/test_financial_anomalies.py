from datetime import date, timedelta
from types import SimpleNamespace

import pytest

from backend.services.financial_anomalies import (
    AlertNotFound, FinancialAlerts, detect_all, detect_category_spikes, normalize_preferences,
)
from tests.intel_helpers import RENT, install_fake_db, tx

TODAY = date(2026, 12, 15)
PREFS = normalize_preferences({})


def _history(user='u1'):
    """~150 days of normal life: Swiggy every 3 days (₹350-450), Amazon every 15 days (₹1,000-1,400)."""
    rows = []
    for i in range(1, 151, 3):
        rows.append(tx(f'sw{i}', [350, 400, 450][i % 3], TODAY - timedelta(days=i), 'food', key='swiggy', user=user))
    for n, i in enumerate(range(5, 151, 15)):
        rows.append(tx(f'am{i}', [1000, 1100, 1200, 1300, 1400][n % 5], TODAY - timedelta(days=i), 'shopping',
                       key='amazon', user=user))
    return rows


def _txn_alerts(rows, prefs=PREFS, subs=(), ids=None):
    found = detect_all(rows, set(), list(subs), prefs, TODAY, ids)
    return {a['transaction_id']: a for a in found['alerts'] if a['transaction_id']}


def test_unusually_large_shopping_expense_is_flagged_with_evidence():
    rows = _history() + [tx('croma', 25000, TODAY - timedelta(days=1), 'shopping', key='croma', raw='Croma')]
    a = _txn_alerts(rows)['croma']
    assert a['type'] == 'large_transaction' and a['severity'] == 'high'
    assert a['confidence'] >= 0.75
    assert a['evidence']['typical_amount'] == 400.0 and a['evidence']['history_count'] == 60
    assert a['dedupe_key'] == 'anomaly:txn:croma'
    assert 'fraud' not in (a['title'] + a['message']).lower()
    assert 'mark it as expected' in a['message']


def test_normal_variation_is_not_flagged():
    rows = _history() + [tx('am-new', 1350, TODAY - timedelta(days=1), 'shopping', key='amazon'),
                         tx('sw-new', 450, TODAY - timedelta(days=1), 'food', key='swiggy')]
    assert _txn_alerts(rows) == {}


def test_much_more_than_usual_at_a_familiar_merchant():
    rows = _history() + [tx('sw-big', 1500, TODAY - timedelta(days=1), 'food', key='swiggy')]
    a = _txn_alerts(rows)['sw-big']
    assert a['type'] == 'unusual_for_merchant'
    assert a['evidence']['merchant_typical'] == 400.0 and a['evidence']['multiple'] == 3.75


def test_bills_card_payments_savings_transfers_refunds_and_duplicates_are_ignored():
    rows = _history() + [
        tx('rent', 18000, TODAY - timedelta(days=2), 'transfers', key='person:suresh_b'),
        tx('cc', 30000, TODAY - timedelta(days=2), 'transfers', key='card_payment'),
        tx('sv', 20000, TODAY - timedelta(days=2), 'transfers', key='me'),
        tx('ref', 25000, TODAY - timedelta(days=2), 'shopping', direction='credit', key='croma', is_refund=True),
        tx('dup', 25000, TODAY - timedelta(days=2), 'shopping', key='croma', duplicate_of='x', review_status='pending'),
    ]
    found = detect_all(rows, {'sv'}, [RENT], PREFS, TODAY)
    assert [a for a in found['alerts'] if a['transaction_id']] == []


def test_thin_history_gives_no_alert_rather_than_a_guess():
    rows = _history()[:5] + [tx('big', 25000, TODAY - timedelta(days=1), 'shopping', key='newshop')]
    assert _txn_alerts(rows) == {}


def test_small_amounts_below_minimum_are_never_alerted():
    rows = _history() + [tx('sw-odd', 1050, TODAY - timedelta(days=1), 'food', key='swiggy')]  # 2.6x usual
    assert 'sw-odd' in _txn_alerts(rows)
    assert _txn_alerts(rows, normalize_preferences({'min_amount': 1100})) == {}


def test_sensitivity_changes_what_is_unusual():
    rows = _history() + [tx('am-1900', 1900, TODAY - timedelta(days=1), 'shopping', key='amazon')]
    assert _txn_alerts(rows, normalize_preferences({'sensitivity': 'normal'})) == {}
    assert _txn_alerts(rows, normalize_preferences({'sensitivity': 'low'})) == {}
    assert 'am-1900' in _txn_alerts(rows, normalize_preferences({'sensitivity': 'high'}))


def test_expected_merchants_and_muted_categories_are_respected():
    rows = _history() + [tx('sw-big', 1500, TODAY - timedelta(days=1), 'food', key='swiggy')]
    assert _txn_alerts(rows, normalize_preferences({'expected_merchants': ['swiggy']})) == {}
    assert _txn_alerts(rows, normalize_preferences({'muted_categories': ['food']})) == {}
    assert _txn_alerts(rows, normalize_preferences({'muted_types': ['unusual_for_merchant']})) == {}


def test_old_transactions_from_an_imported_statement_are_not_alerted():
    rows = _history() + [tx('old', 25000, TODAY - timedelta(days=60), 'shopping', key='croma')]
    assert _txn_alerts(rows, ids={'old'}) == {}


# --- category spikes -------------------------------------------------------------

def _month(year, month, days, amount, category='food', prefix='f'):
    return [tx(f'{prefix}{year}{month:02d}{d:02d}', amount, date(year, month, d), category, key=f'{category}-shop')
            for d in days]


def test_food_spending_surge_is_detected_against_the_same_point_last_months():
    rows = []
    for m in (9, 10, 11):
        rows += _month(2026, m, range(1, 29), 200) + _month(2026, m, range(1, 29), 100, 'entertainment', 'e')
    rows += _month(2026, 12, range(1, 16), 600) + _month(2026, 12, range(1, 16), 100, 'entertainment', 'e')
    spikes = detect_category_spikes(rows, set(), PREFS, TODAY)
    assert [s['evidence']['category'] for s in spikes] == ['food']
    s = spikes[0]
    assert s['evidence']['month_to_date'] == 9000 and s['evidence']['usual_same_day'] == 3000
    assert s['evidence']['ratio'] == 3.0 and s['severity'] == 'high'
    assert s['dedupe_key'] == 'anomaly:category:food:2026-12'


def test_regular_rent_or_emi_to_the_same_payee_is_not_larger_than_usual():
    rent = [tx(f'rent{m}', 18000, date(2026, m, 3), 'transfers', key='person:landlord', raw='UPI/LANDLORD')
            for m in (8, 9, 10, 11, 12)]
    alerts = _txn_alerts(_history() + rent)
    assert 'rent12' not in alerts
    # a much bigger payment to the same payee is still unusual
    jump = tx('rentX', 60000, TODAY - timedelta(days=1), 'transfers', key='person:landlord')
    assert _txn_alerts(_history() + rent + [jump])['rentX']['type'] == 'large_transaction'


def test_one_off_big_purchase_is_not_also_a_category_surge():
    rows = []
    for m in (9, 10, 11):
        rows += _month(2026, m, range(1, 29), 100, 'shopping', 's')
    rows += _month(2026, 12, range(1, 16), 100, 'shopping', 's')
    rows.append(tx('laptop', 45000, date(2026, 12, 10), 'shopping', key='croma'))
    assert detect_category_spikes(rows, set(), PREFS, TODAY) == []
    # the purchase itself is still flagged on its own
    assert _txn_alerts(rows, ids=['laptop'])['laptop']['type'] == 'large_transaction'


def test_front_loaded_spending_is_not_an_early_month_false_alarm():
    rows = []
    for m in (9, 10, 11):
        rows += _month(2026, m, range(1, 11), 500)
    rows += _month(2026, 12, range(1, 11), 500)
    assert detect_category_spikes(rows, set(), PREFS, date(2026, 12, 10)) == []


def test_category_spike_needs_two_prior_months_and_waits_for_day_three():
    one_prior = _month(2026, 11, range(1, 29), 200) + _month(2026, 12, range(1, 16), 600)
    assert detect_category_spikes(one_prior, set(), PREFS, TODAY) == []
    rows = []
    for m in (9, 10, 11):
        rows += _month(2026, m, range(1, 29), 200)
    rows += _month(2026, 12, [1, 2], 5000)
    assert detect_category_spikes(rows, set(), PREFS, date(2026, 12, 2)) == []


# --- storage: de-duplication, lifecycle, isolation ---------------------------------

@pytest.fixture
def db(monkeypatch):
    fake = install_fake_db(monkeypatch)
    fake.tables['user_profiles'] = [{'id': 'u1', 'alert_preferences': {}}, {'id': 'u2', 'alert_preferences': {}}]
    fake.tables['raw_transactions'] = _history() + [
        tx('croma', 25000, TODAY - timedelta(days=1), 'shopping', key='croma', raw='Croma'),
        tx('sw-big', 1500, TODAY - timedelta(days=2), 'food', key='swiggy')]
    return fake


def test_scanning_twice_never_duplicates_alerts(db):
    first = FinancialAlerts.scan('u1', today=TODAY)
    second = FinancialAlerts.scan('u1', today=TODAY)
    assert first['created'] >= 2 and second['created'] == 0
    keys = [a['dedupe_key'] for a in db.tables['financial_alerts']]
    assert len(keys) == len(set(keys)) == first['created']


def test_dismissed_alert_is_never_resurrected(db):
    FinancialAlerts.scan('u1', today=TODAY)
    croma = next(a for a in db.tables['financial_alerts'] if a['transaction_id'] == 'croma')
    FinancialAlerts.set_status('u1', croma['id'], 'dismissed')
    stats = FinancialAlerts.scan('u1', today=TODAY)
    assert stats['suppressed'] >= 1
    assert next(a for a in db.tables['financial_alerts'] if a['transaction_id'] == 'croma')['status'] == 'dismissed'


def test_severity_escalation_updates_in_place_and_shows_again(db):
    FinancialAlerts.scan('u1', today=TODAY)
    a = next(x for x in db.tables['financial_alerts'] if x['transaction_id'] == 'sw-big')
    FinancialAlerts.set_status('u1', a['id'], 'seen')
    next(r for r in db.tables['raw_transactions'] if r['id'] == 'sw-big')['amount'] = 5000  # corrected upward
    FinancialAlerts.scan('u1', today=TODAY)
    rows = [x for x in db.tables['financial_alerts'] if x['transaction_id'] == 'sw-big']
    assert len(rows) == 1 and rows[0]['severity'] == 'high' and rows[0]['status'] == 'new'
    assert rows[0]['type'] == 'large_transaction'


def test_marking_expected_teaches_the_merchant(db):
    FinancialAlerts.scan('u1', today=TODAY)
    a = next(x for x in db.tables['financial_alerts'] if x['transaction_id'] == 'sw-big')
    FinancialAlerts.set_status('u1', a['id'], 'expected')
    assert 'swiggy' in FinancialAlerts.preferences('u1')['expected_merchants']


def test_unread_count_and_mark_all_seen(db):
    FinancialAlerts.scan('u1', today=TODAY)
    n = FinancialAlerts.unread_count('u1')['unread']
    assert n >= 2
    assert FinancialAlerts.mark_all_seen('u1') == n
    assert FinancialAlerts.unread_count('u1')['unread'] == 0


def test_users_never_see_or_change_each_others_alerts(db):
    FinancialAlerts.scan('u1', today=TODAY)
    assert FinancialAlerts.list_alerts('u2') == []
    any_alert = db.tables['financial_alerts'][0]
    with pytest.raises(AlertNotFound):
        FinancialAlerts.set_status('u2', any_alert['id'], 'dismissed')
    assert any_alert['status'] == 'new'


def test_import_triggers_a_scan_of_only_the_new_rows_and_never_fails_the_import(monkeypatch):
    from backend.services import file_import_service as fis
    from backend.services.roundup_service import RoundUpService
    from backend.services.subscription_killer import SubscriptionKiller
    monkeypatch.setattr(RoundUpService, 'reconcile_imported', lambda *a, **k: None)
    monkeypatch.setattr(SubscriptionKiller, 'refresh', lambda *a, **k: None)
    calls = []
    monkeypatch.setattr(FinancialAlerts, 'scan', lambda uid, transaction_ids=None, **k: calls.append((uid, transaction_ids)))
    saved = [SimpleNamespace(_fingerprint='fp1', amount=1, direction='debit', transaction_date=TODAY, vpa=None,
                             payment_method=None, description=None)]
    fis.FileImportService._after_import('u1', saved, {'fp1': 'id-1'})
    assert calls == [('u1', ['id-1'])]

    def boom(*a, **k):
        raise RuntimeError('db down')
    monkeypatch.setattr(FinancialAlerts, 'scan', boom)
    fis.FileImportService._after_import('u1', saved, {'fp1': 'id-1'})  # must not raise
