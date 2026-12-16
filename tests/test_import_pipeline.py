"""End-to-end import: extraction -> identity -> categories -> review flags -> dedup -> save."""

from datetime import datetime

import pytest

from backend.pipelines import categorize
from backend.services import file_import_service as fis
from tests.fake_supabase import FakeSupabase

CSV = (
    b'Date,Narration,Withdrawal Amt,Deposit Amt,Closing Balance\n'
    b'10/06/2026,NETFLIX SUBSCRIPTION,499.00,,9501.00\n'
    b'11/06/2026,UBER TRIP,250.00,,9251.00\n'
    b'11/06/2026,UBER TRIP,250.00,,9001.00\n'
    b'12/06/2026,AMAZON ORDER,1200.00,,7801.00\n'
    b'14/06/2026,REFUND AMAZON,,300.00,8101.00\n'
    b'15/06/2026,REFUND FLIPKART,,150.00,8251.00\n'
)


@pytest.fixture
def db(monkeypatch):
    fake = FakeSupabase()
    monkeypatch.setattr(fis, 'supabase', fake)
    monkeypatch.setattr(categorize, 'load_user_merchant_overrides', lambda uid, keys: {})
    monkeypatch.setattr(categorize, 'load_cache', lambda keys: {})
    monkeypatch.setattr(categorize, 'save_cache', lambda entries: None)
    monkeypatch.setattr(categorize, 'ai_categorize', lambda items, uid: None)  # AI "down"
    hooks = []
    monkeypatch.setattr(fis.FileImportService, '_after_import',
                        staticmethod(lambda uid, saved, ids: hooks.append((uid, len(saved), len(ids)))))
    fake.hooks = hooks
    return fake


def _rows(db):
    return {r['raw_text'] + '|' + r['transaction_date'] + '|' + str(r['amount']): r
            for r in db.tables['raw_transactions']}


def test_statement_import_flags_links_and_dedupes(db):
    out = fis.FileImportService.parse_csv(CSV, 'u1')
    assert out['success'] and out['imported'] == 6
    rows = db.tables['raw_transactions']

    netflix = next(r for r in rows if r['merchant_key'] == 'netflix')
    assert netflix['merchant_match_method'] == 'alias' and netflix['merchant_confidence'] == 0.95
    assert netflix['merchant_raw'] == 'NETFLIX SUBSCRIPTION'
    assert netflix['balance_after'] == 9501.0
    assert netflix['review_status'] is None and netflix['review_reasons'] == []

    ubers = sorted((r for r in rows if r['merchant_key'] == 'uber'), key=lambda r: r['fingerprint'])
    assert ubers[0]['review_status'] is None
    assert 'possible_duplicate' in ubers[1]['review_reasons']
    assert ubers[1]['duplicate_of'] == ubers[0]['id']          # linked after insert

    purchase = next(r for r in rows if r['merchant_key'] == 'amazon' and r['direction'] == 'debit')
    refund = next(r for r in rows if r['merchant_key'] == 'amazon' and r['direction'] == 'credit')
    assert refund['is_refund'] and refund['refund_of'] == purchase['id']
    assert 'unmatched_refund' not in refund['review_reasons']

    orphan = next(r for r in rows if r['merchant_key'] == 'flipkart')
    assert 'unmatched_refund' in orphan['review_reasons'] and orphan['review_status'] == 'pending'

    assert out['needs_review'] == sum(1 for r in rows if r['review_reasons'])
    assert out['review_breakdown']['possible_duplicate'] == 1
    assert db.hooks == [('u1', 6, 6)]

    # Re-importing the same file adds nothing
    again = fis.FileImportService.parse_csv(CSV, 'u1')
    assert again['imported'] == 0 and again['duplicates_skipped'] == 6


def test_sms_for_a_purchase_already_on_a_statement(db):
    fis.FileImportService.parse_csv(CSV, 'u1')
    # Same Netflix charge as the statement: same normalized merchant -> exact duplicate, skipped
    out = fis.FileImportService.parse_sms(
        'Rs.499.00 debited from A/c XX1234 on 10-06-26 to NETFLIX. Avl Bal Rs.9,501.00 -SBI', 'u1')
    assert out['duplicate'] is True
    # Unidentifiable payee, same amount, a day later, different source -> kept but flagged
    out = fis.FileImportService.parse_sms(
        'Rs.1200.00 debited from A/c XX1234 on 13-06-26. Info: POS 4411 QXZ. Avl Bal Rs.7,000.00', 'u1')
    assert out['success'] and out['imported'] == 1
    row = db.tables['raw_transactions'][-1]
    assert 'possible_duplicate' in row['review_reasons']
    assert row['balance_after'] == 7000.0


def test_failed_payment_sms_is_not_imported(db, monkeypatch):
    from backend.services import subscription_killer as sk
    calls = []
    monkeypatch.setattr(sk.SubscriptionKiller, 'record_failed_payment',
                        staticmethod(lambda uid, key, amount, at: calls.append((key, amount)) or True))
    out = fis.FileImportService.parse_sms(
        'Your payment of Rs.649 to NETFLIX via autopay has failed due to insufficient balance.', 'u1',
        received_at=datetime(2026, 12, 5, 9, 0))
    assert out['success'] is False and out['reason'] == 'failed_payment'
    assert out['failed_payment']['subscription_flagged'] is True
    assert calls == [('netflix', 649.0)]
    assert 'raw_transactions' not in db.tables
