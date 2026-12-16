from datetime import date

import pytest

from backend.pipelines import categorize, merchants
from backend.pipelines.transaction import ParsedTransaction


@pytest.fixture(autouse=True)
def no_db(monkeypatch):
    monkeypatch.setattr(categorize, 'load_overrides', lambda uid, keys: {})
    monkeypatch.setattr(categorize, 'load_cache', lambda keys: {})
    saved = []
    monkeypatch.setattr(categorize, 'save_cache', lambda entries: saved.extend(entries))
    return saved


def _txn(raw, direction='debit', amount=100.0, method=None, hint=None, desc=None):
    t = ParsedTransaction(amount=amount, transaction_date=date(2026, 12, 1), direction=direction,
                          source='sms', description=desc or raw or '', merchant_raw=raw,
                          payment_method=method, counterparty_hint=hint)
    merchants.apply(t)
    return t


def _fail_ai(items, uid):
    raise AssertionError('AI should not be called')


def test_rule_tiers_without_ai():
    txns = [_txn('SWIGGY'), _txn('RAMESH KUMAR', method='upi'), _txn('ATM WDL'),
            _txn('SHARMA MEDICAL STORE'), _txn('SALARY', direction='credit'),
            _txn('KAMAT HOTEL VIDYARTHI BHAVAN')]
    stats = categorize.categorize_batch(txns, 'u1', ai_fn=_fail_ai)
    assert [t.category for t in txns] == ['food', 'transfers', 'other', 'health', 'income', 'food']
    assert [t.category_source for t in txns] == ['alias', 'rule', 'rule', 'keyword', 'rule', 'keyword']
    assert stats['ai'] == 0


def test_override_beats_everything(monkeypatch):
    monkeypatch.setattr(categorize, 'load_overrides', lambda uid, keys: {'swiggy': 'groceries'})
    t = _txn('SWIGGY')
    categorize.categorize_batch([t], 'u1', ai_fn=_fail_ai)
    assert (t.category, t.category_source, t.category_confidence) == ('groceries', 'user', 1.0)


def test_cache_hit(monkeypatch):
    monkeypatch.setattr(categorize, 'load_cache', lambda keys: {'zxq_traders': ('shopping', 0.9)})
    t = _txn('ZXQ TRADERS')
    categorize.categorize_batch([t], 'u1', ai_fn=_fail_ai)
    assert (t.category, t.category_source) == ('shopping', 'cache')


def test_ai_batch_dedupes_merchants_validates_and_caches(no_db):
    calls = []

    def fake_ai(items, uid):
        calls.append(items)
        return {items[0]['id']: ('entertainment', 0.9), items[1]['id']: ('not-a-category', 0.99)}

    txns = [_txn('ZXQ TRADERS'), _txn('ZXQ TRADERS'), _txn('QWERTY LLP')]
    stats = categorize.categorize_batch(txns, 'u1', ai_fn=fake_ai)
    assert len(calls) == 1 and len(calls[0]) == 2          # one call, unique merchants only
    assert txns[0].category == txns[1].category == 'entertainment'
    assert (txns[2].category, txns[2].category_confidence) == ('other', 0.0)  # invalid slug coerced
    assert stats['ai'] == 3
    assert [e['merchant_key'] for e in no_db] == ['zxq_traders']  # only confident merchant cached


def test_ai_down_marks_pending():
    t = _txn('ZXQ TRADERS')
    stats = categorize.categorize_batch([t], 'u1', ai_fn=lambda items, uid: None)
    assert (t.category, t.category_source, t.category_confidence) == ('other', 'pending', 0.0)
    assert stats['pending'] == 1


def test_ai_payload_has_no_personal_data():
    seen = []

    def spy(items, uid):
        seen.extend(items)
        return {}

    t = _txn(None, desc='Rs.500 debited from A/c XX1234 ref 634412345678 to qwerty.zxv@okaxis Avl Bal Rs.9,000', method='upi')
    t.counterparty_type, t.merchant, t.merchant_key = 'unknown', None, None
    categorize.categorize_batch([t], 'u1', ai_fn=spy)
    payload = str(seen)
    for secret in ('1234', '634412345678', '@okaxis', '9,000', 'XX'):
        assert secret not in payload


def test_category_confidence_capped_by_merchant_identity():
    t = _txn(None, desc='Rs.200 spent at NETFLIX and SPOTIFY on card')  # two brands -> ambiguous
    assert t.merchant_match_method == 'ambiguous'
    categorize.categorize_batch([t], 'u1', ai_fn=_fail_ai)
    assert t.category_source == 'alias'
    assert t.category_confidence <= t.merchant_confidence < 0.5


def test_guessed_identity_never_written_to_global_cache(no_db):
    t = _txn('SWIGY ORDER')
    assert t.merchant_match_method == 'fuzzy'
    assert not categorize.cacheable_identity(t)
    t2 = _txn('ZXQ TRADERS')
    assert categorize.cacheable_identity(t2)  # identity read from its own text
    t3 = _txn('QZXV PLLK')
    t3.counterparty_type = 'merchant'
    assert not categorize.cacheable_identity(t3)  # too uncertain (0.3)


def test_guessed_identity_ignores_cache(monkeypatch):
    monkeypatch.setattr(categorize, 'load_cache', lambda keys: {'swiggy': ('shopping', 0.9)})
    t = _txn(None, desc='Rs.200 at ZOMATO and SWIGGY')
    t.default_category = None  # force past the alias tier
    categorize.categorize_batch([t], 'u1', ai_fn=lambda items, uid: None)
    assert t.category_source != 'cache'


def test_display_name_override_applied(monkeypatch):
    monkeypatch.setattr(categorize, 'load_user_merchant_overrides',
                        lambda uid, keys: {'zxq_traders': {'category': None, 'display_name': 'Corner Shop'}})
    t = _txn('ZXQ TRADERS')
    categorize.apply_display_overrides([t], 'u1')
    assert t.merchant == 'Corner Shop' and t.display_name == 'Corner Shop'
