from datetime import date, timedelta

import pytest
from dateutil.relativedelta import relativedelta

from backend.services.subscription_killer import (
    SubscriptionKiller, analyze_series, compute_alerts, counts_as_commitment, monthly_equivalent,
)

TODAY = date(2026, 12, 8)


def _monthly(n, start=date(2026, 6, 5), amount=199.0):
    return [start + relativedelta(months=i) for i in range(n)], [amount] * n


# --- analyze_series ----------------------------------------------------------

@pytest.mark.parametrize('step, interval', [
    (relativedelta(weeks=1), 'weekly'),
    (relativedelta(months=1), 'monthly'),
    (relativedelta(months=3), 'quarterly'),
    (relativedelta(years=1), 'yearly'),
])
def test_intervals(step, interval):
    start = date(2023, 1, 31)
    dates = [start + step * i for i in range(3)]
    a = analyze_series(dates, [100.0] * 3, today=dates[-1])
    assert a['regular'] and a['interval_type'] == interval
    assert a['next_expected_date'] == dates[-1] + step


def test_next_date_is_calendar_aware():
    a = analyze_series([date(2026, 10, 31), date(2026, 11, 30)], [99, 99], today=date(2026, 12, 1))
    assert a['next_expected_date'] == date(2026, 12, 30)


def test_irregular_repeat_purchases_are_not_regular():
    dates = [date(2026, 6, 1), date(2026, 6, 4), date(2026, 6, 20), date(2026, 7, 2), date(2026, 8, 30)]
    a = analyze_series(dates, [250, 180, 320, 90, 410], today=TODAY)
    assert a['regular'] is False


def test_one_skipped_month_still_regular():
    dates = [date(2026, 5, 5), date(2026, 6, 5), date(2026, 8, 5), date(2026, 9, 5)]
    assert analyze_series(dates, [199] * 4, today=date(2026, 9, 10))['regular']


def test_price_increase_is_kept_and_reported():
    dates, _ = _monthly(5)
    a = analyze_series(dates, [199, 199, 199, 249, 249], today=dates[-1])
    assert a['amount_stable']
    assert (a['previous_amount'], a['estimated_amount']) == (199, 249)
    assert a['price_changed_at'] == dates[3]


def test_trial_then_conversion():
    dates = [date(2026, 8, 1), date(2026, 8, 31), date(2026, 9, 30), date(2026, 10, 30)]
    a = analyze_series(dates, [2, 649, 649, 649], today=date(2026, 11, 2))
    assert a['trial_started_at'] == date(2026, 8, 1)
    assert a['trial_converted_at'] == date(2026, 8, 31)
    assert a['interval_type'] == 'monthly' and a['estimated_amount'] == 649


def test_single_tiny_charge_is_a_trial():
    a = analyze_series([date(2026, 12, 1)], [1.0], today=TODAY)
    assert a['is_trial'] and a['payment_status'] == 'trial'


def test_missed_payment_after_grace():
    dates, amounts = _monthly(3, start=date(2026, 7, 5))  # last 2026-09-05, next 10-05, grace 7
    assert analyze_series(dates, amounts, today=date(2026, 10, 12))['payment_status'] == 'ok'
    assert analyze_series(dates, amounts, today=date(2026, 10, 13))['payment_status'] == 'missed'


# --- classify_group ----------------------------------------------------------

def _rows(name, key, dates, amounts, ctype='merchant', conf=0.95, category=None):
    return [{'id': f'{key}-{i}', 'raw_text': name, 'merchant_key': key, 'counterparty_type': ctype,
             'merchant_confidence': conf, 'category': category, 'amount': a,
             'transaction_date': d.isoformat()} for i, (d, a) in enumerate(zip(dates, amounts))]


def test_known_service_is_high_confidence_subscription():
    dates, amounts = _monthly(4, start=date(2026, 8, 5))
    det = SubscriptionKiller.classify_group(_rows('Netflix', 'netflix', dates, amounts), TODAY)
    assert det['kind'] == 'subscription' and det['confidence'] >= 0.9
    assert counts_as_commitment({'confidence': det['confidence']})


def test_grocery_repeat_visits_are_not_subscriptions():
    dates = [date(2026, 9, 2), date(2026, 9, 9), date(2026, 9, 21), date(2026, 10, 3), date(2026, 10, 30)]
    rows = _rows('DMart', 'dmart', dates, [1450, 980, 2210, 760, 1330], category='groceries')
    assert SubscriptionKiller.classify_group(rows, TODAY) is None


def test_identified_merchant_needs_three_fixed_charges():
    dates, amounts = _monthly(2, start=date(2026, 10, 3), amount=999)
    assert SubscriptionKiller.classify_group(_rows('Zen Yoga Studio', 'zen_yoga', dates, amounts), TODAY) is None
    dates, amounts = _monthly(3, start=date(2026, 9, 3), amount=999)
    det = SubscriptionKiller.classify_group(_rows('Zen Yoga Studio', 'zen_yoga', dates, amounts), TODAY)
    assert det and det['confidence'] < 0.7  # plausible, but the user must confirm


def test_variable_utility_bill_is_a_bill():
    dates, _ = _monthly(4, start=date(2026, 8, 12))
    det = SubscriptionKiller.classify_group(
        _rows('BESCOM Electricity', 'bescom', dates, [1210, 1630, 980, 1420], category='bills'), TODAY)
    assert det['kind'] == 'bill' and det['confidence'] >= 0.7


def test_rent_to_a_person_needs_confirmation():
    dates, _ = _monthly(4, start=date(2026, 8, 1))
    det = SubscriptionKiller.classify_group(
        _rows('Suresh B', 'person:suresh_b', dates, [18000] * 4, ctype='person', conf=0.85), TODAY)
    assert det['kind'] == 'bill' and det['confidence'] <= 0.55
    assert 'suspicious_txn' not in det


def test_unidentified_fixed_charge_is_suspicious():
    dates, _ = _monthly(4, start=date(2026, 8, 9))
    det = SubscriptionKiller.classify_group(
        _rows('Pmt Xq77', 'pmt_xq77', dates, [299] * 4, ctype='unknown', conf=0.3), TODAY)
    assert det['confidence'] <= 0.5
    assert det['suspicious_txn']['id'] == 'pmt_xq77-3'  # the latest charge


def test_single_charge_of_known_service_is_unconfirmed():
    det = SubscriptionKiller.classify_group(_rows('Spotify', 'spotify', [date(2026, 12, 1)], [119]), TODAY)
    assert det['confidence'] <= 0.45 and det['next_expected_date'] == '2027-01-01'


def test_bank_entries_are_never_subscriptions():
    dates, _ = _monthly(4)
    rows = _rows('Credit Card Payment', 'card_payment', dates, [5000] * 4, ctype='bank')
    assert SubscriptionKiller.classify_group(rows, TODAY) is None


def test_known_service_word_boundaries():
    assert SubscriptionKiller.is_known_service('Jio Prepaid')
    assert not SubscriptionKiller.is_known_service('JioMart groceries')


def test_pending_duplicates_are_ignored_when_grouping():
    rows = [{'merchant_key': 'netflix', 'raw_text': 'Netflix'},
            {'merchant_key': 'netflix', 'raw_text': 'Netflix', 'review_status': 'pending',
             'review_reasons': ['possible_duplicate']}]
    assert len(SubscriptionKiller._group_rows(rows)['netflix']) == 1


# --- alerts + money -----------------------------------------------------------

def test_alerts():
    sub = {'estimated_amount': 249, 'previous_amount': 199, 'price_changed_at': '2026-11-20',
           'next_expected_date': (TODAY + timedelta(days=2)).isoformat(), 'payment_status': 'ok',
           'confidence': 0.6, 'user_status': 'detected', 'trial_converted_at': '2026-11-20'}
    types = {a['type'] for a in compute_alerts(sub, TODAY)}
    assert types == {'price_increase', 'upcoming_charge', 'needs_confirmation', 'trial_converted'}
    assert {a['type'] for a in compute_alerts({**sub, 'payment_status': 'failed', 'user_status': 'confirmed'}, TODAY)} \
        >= {'failed_payment'}
    assert compute_alerts({**sub, 'is_cancelled': True}, TODAY) == []
    assert compute_alerts({**sub, 'user_status': 'dismissed'}, TODAY) == []


def test_commitment_rules():
    assert counts_as_commitment({'user_status': 'confirmed', 'confidence': 0.3})
    assert not counts_as_commitment({'user_status': 'detected', 'confidence': 0.5})
    assert not counts_as_commitment({'user_status': 'confirmed', 'is_cancelled': True})
    assert not counts_as_commitment({'user_status': 'dismissed', 'confidence': 1.0})
    assert counts_as_commitment({'estimated_amount': 99})  # legacy row, saved before confidence existed


def test_monthly_equivalent_handles_every_interval():
    assert monthly_equivalent(300, 'quarterly') == 100
    assert monthly_equivalent(1200, 'yearly') == 100
    assert round(monthly_equivalent(120, 'weekly'), 2) == 520.0
    assert monthly_equivalent(99, None) == 99


# --- saving detections respects user decisions -------------------------------------

def test_save_respects_dismissed_confirmed_cancelled_and_failed(monkeypatch):
    from tests.fake_supabase import FakeSupabase
    from backend.services import subscription_killer as sk
    db = FakeSupabase()
    monkeypatch.setattr(sk, 'supabase', db)
    db.tables['subscriptions'] = [
        {'id': '1', 'user_id': 'u', 'merchant': 'gaana', 'merchant_key': 'gaana', 'user_status': 'dismissed',
         'is_cancelled': False},
        {'id': '2', 'user_id': 'u', 'merchant': 'zen yoga', 'merchant_key': 'zen', 'user_status': 'confirmed',
         'is_cancelled': False, 'next_expected_date': '2026-01-01', 'interval_type': 'monthly', 'payment_status': 'ok'},
        {'id': '3', 'user_id': 'u', 'merchant': 'old thing', 'user_status': 'detected', 'is_cancelled': False},
        {'id': '4', 'user_id': 'u', 'merchant': 'hotstar', 'user_status': 'detected', 'is_cancelled': True},
        {'id': '5', 'user_id': 'u', 'merchant': 'netflix', 'merchant_key': 'netflix', 'user_status': 'confirmed',
         'is_cancelled': False, 'payment_status': 'failed', 'last_failed_at': '2026-12-06T08:00:00'},
        {'id': '6', 'user_id': 'other', 'merchant': 'old thing', 'user_status': 'detected', 'is_cancelled': False},
    ]
    base = {'estimated_amount': 99, 'occurrences': 3, 'interval_type': 'monthly', 'first_seen': '2026-10-05',
            'last_seen': '2026-12-05', 'next_expected_date': '2027-01-05', 'confidence': 0.9,
            'payment_status': 'ok', 'kind': 'subscription'}
    detections = [
        {**base, 'merchant': 'gaana', 'merchant_key': 'gaana'},       # dismissed: must not come back
        {**base, 'merchant': 'netflix', 'merchant_key': 'netflix'},   # failed after last charge: stays failed
        {**base, 'merchant': 'spotify', 'merchant_key': 'spotify'},   # new
    ]
    res = SubscriptionKiller.save_detected_subscriptions('u', detections)
    assert res['success'] and res['saved'] == 2 and res['pruned'] == 1
    rows = {(r['user_id'], r['merchant']): r for r in db.tables['subscriptions']}
    assert rows[('u', 'gaana')]['user_status'] == 'dismissed'
    assert rows[('u', 'netflix')]['payment_status'] == 'failed'
    assert rows[('u', 'netflix')]['user_status'] == 'confirmed'      # never overwritten
    assert ('u', 'spotify') in rows
    assert ('u', 'old thing') not in rows                              # stale detection pruned
    assert ('other', 'old thing') in rows                              # another user's row untouched
    assert ('u', 'hotstar') in rows                                    # cancelled history kept
    assert rows[('u', 'zen yoga')]['payment_status'] == 'missed'       # confirmed, stopped charging


def test_totals_count_only_accepted_subscriptions(monkeypatch):
    from tests.fake_supabase import FakeSupabase
    from backend.services import subscription_killer as sk
    db = FakeSupabase()
    monkeypatch.setattr(sk, 'supabase', db)
    base = {'user_id': 'u', 'interval_type': 'monthly', 'is_cancelled': False, 'payment_status': 'ok'}
    db.tables['subscriptions'] = [
        {**base, 'id': '1', 'merchant': 'netflix', 'estimated_amount': 499, 'confidence': 0.45, 'user_status': 'detected'},
        {**base, 'id': '2', 'merchant': 'spotify', 'estimated_amount': 119, 'confidence': 0.45, 'user_status': 'confirmed'},
        {**base, 'id': '3', 'merchant': 'gaana', 'estimated_amount': 99, 'confidence': 0.9, 'user_status': 'dismissed'},
        {**base, 'id': '4', 'merchant': 'legacy gym', 'estimated_amount': 1200},          # saved before migration 002
        {**base, 'id': '5', 'merchant': 'hotstar', 'estimated_amount': 299, 'is_cancelled': True},
    ]
    s = SubscriptionKiller.calculate_savings('u')
    assert (s['total_active'], s['monthly_active']) == (2, 1319.0)        # spotify (confirmed) + legacy gym
    assert (s['needs_confirmation'], s['monthly_unconfirmed']) == (1, 499.0)
    assert (s['total_cancelled'], s['monthly_cancelled']) == (1, 299.0)
    legacy = next(x for x in SubscriptionKiller.get_user_subscriptions('u') if x['id'] == '4')
    assert 'needs_confirmation' not in {a['type'] for a in legacy['alerts']}  # agrees with counts_as_commitment
