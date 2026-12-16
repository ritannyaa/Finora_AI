from datetime import date

from backend.pipelines import merchants
from backend.pipelines.transaction import ParsedTransaction
from backend.services.file_import_service import (
    compute_review_flags, find_near_duplicate, find_refund_origin, is_refund,
)


def _txn(raw, amount=499.0, day=15, direction='debit', source='csv', desc=None, ref=None,
         category='entertainment', conf=0.95, cat_source='alias', method='rules'):
    t = ParsedTransaction(amount=amount, transaction_date=date(2026, 6, day), direction=direction,
                          source=source, description=desc or raw or '', merchant_raw=raw,
                          reference_id=ref, extraction_method=method)
    merchants.apply(t)
    t.category, t.category_confidence, t.category_source = category, conf, cat_source
    return t


def _row(id, merchant_key, amount=499.0, day=15, direction='debit', source='sms', ref=None, ctype='merchant'):
    return {'id': id, 'merchant_key': merchant_key, 'amount': amount, 'direction': direction,
            'transaction_date': f'2026-06-{day:02d}', 'source': source, 'reference_id': ref,
            'counterparty_type': ctype, 'raw_text': merchant_key}


def test_clean_known_merchant_has_no_flags():
    reasons, details = compute_review_flags(_txn('NETFLIX'), [], [], False)
    assert reasons == [] and details == {}


def test_unknown_merchant_and_uncertain_category():
    t = _txn('QZXV', category='other', conf=0.0, cat_source='pending')
    reasons, details = compute_review_flags(t, [], [], False)
    assert {'unknown_merchant', 'uncertain_category'} <= set(reasons)
    assert details['unknown_merchant']['method'] == 'text'


def test_people_and_bank_entries_are_not_unknown_merchants():
    person = _txn('RAMESH KUMAR', category='transfers', conf=1.0)
    person.payment_method = 'upi'
    merchants.apply(person)
    atm = _txn('ATM WDL SBI', category='other', conf=1.0)
    for t in (person, atm):
        assert 'unknown_merchant' not in compute_review_flags(t, [], [], False)[0]


def test_ai_extracted_rows_are_flagged():
    assert 'ai_extracted' in compute_review_flags(_txn('NETFLIX', method='ai'), [], [], False)[0]


def test_near_duplicate_from_other_source_within_two_days():
    t = _txn('NETFLIX', day=16, source='csv')
    dup = find_near_duplicate(t, [_row('a', 'netflix', day=15, source='sms')])
    assert dup and dup['id'] == 'a'
    reasons, details = compute_review_flags(t, [_row('a', 'netflix', day=15, source='sms')], [], False)
    assert 'possible_duplicate' in reasons and details['duplicate_of'] == {'id': 'a'}


def test_near_duplicate_rules_out_real_differences():
    t = _txn('NETFLIX', day=15, source='csv', ref='111111')
    assert find_near_duplicate(t, [_row('a', 'netflix', source='csv')]) is None            # same source
    assert find_near_duplicate(t, [_row('a', 'netflix', day=19)]) is None                   # 4 days apart
    assert find_near_duplicate(t, [_row('a', 'netflix', amount=500)]) is None               # amount differs
    assert find_near_duplicate(t, [_row('a', 'spotify')]) is None                           # both known, differ
    assert find_near_duplicate(t, [_row('a', 'netflix', ref='222222')]) is None             # different bank refs
    assert find_near_duplicate(t, [_row('a', 'netflix', direction='credit')]) is None       # direction differs


def test_near_duplicate_when_one_side_unidentified():
    t = _txn('NETFLIX', source='csv')
    assert find_near_duplicate(t, [_row('a', None, ctype='unknown')])['id'] == 'a'


def test_identical_rows_in_one_import_are_flagged_with_link():
    first = _txn('NETFLIX')
    second = _txn('NETFLIX')
    from backend.pipelines.transaction import fingerprint_base
    batch = [{'fingerprint': fingerprint_base(first) + '#1', 'fingerprint_base': fingerprint_base(first)}]
    reasons, details = compute_review_flags(second, [], batch, in_batch_repeat=True)
    assert 'possible_duplicate' in reasons
    assert details['duplicate_of'] == {'fingerprint': fingerprint_base(first) + '#1'}


def test_refund_detection_and_matching():
    refund = _txn('AMAZON', amount=300, day=20, direction='credit', desc='REFUND AMAZON ORDER')
    assert is_refund(refund)
    assert not is_refund(_txn('AMAZON', direction='credit', desc='AMAZON CASHBACK'))
    purchases = [_row('p1', 'amazon', amount=1200, day=10), _row('p2', 'amazon', amount=320, day=12),
                 _row('p3', 'amazon', amount=200, day=13), _row('p4', 'flipkart', amount=300, day=14)]
    assert find_refund_origin(refund, purchases)['id'] == 'p2'   # closest amount >= refund
    reasons, details = compute_review_flags(refund, purchases, [], False)
    assert 'unmatched_refund' not in reasons and details['refund_of'] == {'id': 'p2'}


def test_unmatched_refund_is_flagged():
    refund = _txn('AMAZON', amount=300, day=20, direction='credit', desc='REFUND AMAZON ORDER')
    late_purchase = [_row('p1', 'amazon', amount=500, day=25)]  # after the refund: can't be its origin
    reasons, _ = compute_review_flags(refund, late_purchase, [], False)
    assert 'unmatched_refund' in reasons


def test_refund_matched_within_same_import():
    refund = _txn('AMAZON', amount=300, day=20, direction='credit', desc='REVERSAL AMAZON')
    batch = [{'fingerprint': 'fp#1', 'fingerprint_base': 'fp', 'amount': 300.0,
              'transaction_date': date(2026, 6, 18), 'direction': 'debit', 'merchant_key': 'amazon'}]
    _, details = compute_review_flags(refund, [], batch, False)
    assert details['refund_of'] == {'fingerprint': 'fp#1'}
