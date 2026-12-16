from datetime import datetime

from backend.pipelines.ai_extract import ai_extract

STATEMENT = """ACME BANK
12 Nov 2026  WEIRD LAYOUT SHOP   1,299.00
13 Nov 2026  ANOTHER PLACE         450.50
"""


def _ai(rows):
    return lambda text, uid, max_tokens: ({'transactions': rows}, None, 10)


def test_accepts_grounded_rows():
    txns, err, rejected = ai_extract(STATEMENT, 'pdf', 'u1', ai_fn=_ai([
        {'date': '2026-11-12', 'merchant': 'WEIRD LAYOUT SHOP', 'amount': 1299, 'direction': 'debit'},
    ]))
    assert err is None and rejected == 0 and len(txns) == 1
    t = txns[0]
    assert t.extraction_method == 'ai' and t.extraction_confidence <= 0.6
    assert t.merchant_raw == 'WEIRD LAYOUT SHOP'
    assert '1,299.00' in t.description


def test_rejects_hallucinated_amount_date_and_merchant():
    txns, err, rejected = ai_extract(STATEMENT, 'pdf', 'u1', ai_fn=_ai([
        {'date': '2026-11-12', 'merchant': 'X', 'amount': 999, 'direction': 'debit'},       # amount not in text
        {'date': '2026-11-20', 'merchant': 'X', 'amount': 450.5, 'direction': 'debit'},     # date not in text
        {'date': '2026-11-13', 'merchant': 'Made Up', 'amount': 450.5, 'direction': 'debit'},  # merchant dropped
        {'date': '2026-11-13', 'merchant': None, 'amount': 450.5, 'direction': 'sideways'},  # bad direction
    ]))
    assert rejected == 3 and len(txns) == 1
    assert txns[0].merchant_raw is None


def test_sms_without_date_uses_received_time():
    received = datetime(2026, 12, 7, 9, 0)
    txns, _, _ = ai_extract('Debit of INR 75 at TEA STALL', 'sms', 'u1', received_at=received, ai_fn=_ai([
        {'date': '2026-12-01', 'merchant': 'TEA STALL', 'amount': 75, 'direction': 'debit'},
    ]))
    assert txns[0].transaction_date == received.date() and txns[0].date_source == 'received'


def test_ai_error_is_returned():
    txns, err, _ = ai_extract(STATEMENT, 'pdf', 'u1', ai_fn=lambda *a: (None, 'Invalid API Key', 0))
    assert txns == [] and err == 'Invalid API Key'
