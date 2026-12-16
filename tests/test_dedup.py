from datetime import date

from backend.pipelines import merchants
from backend.pipelines.extract_sms import extract_sms
from backend.pipelines.extract_statement import extract_csv
from backend.pipelines.transaction import fingerprint_base, validate, ParsedTransaction


def test_sms_and_statement_line_for_same_purchase_collide():
    sms = extract_sms('Rs.499.00 debited from A/c XX1234 on 15-06-26 to NETFLIX. Avl Bal Rs.42,501.00 -SBI').txn
    stmt = extract_csv(b'Date,Narration,Withdrawal Amt,Deposit Amt\n15/06/2026,NETFLIX SUBSCRIPTION,499.00,\n').txns[0]
    merchants.apply(sms)
    merchants.apply(stmt)
    assert fingerprint_base(sms) == fingerprint_base(stmt)


def test_direction_is_part_of_identity():
    a = ParsedTransaction(amount=100, transaction_date=date(2026, 12, 1), direction='debit', source='csv', description='X')
    b = ParsedTransaction(amount=100, transaction_date=date(2026, 12, 1), direction='credit', source='csv', description='X')
    assert fingerprint_base(a) != fingerprint_base(b)


def test_validate_rejects_bad_rows():
    t = ParsedTransaction(amount=-5, transaction_date=date(2099, 1, 1), direction='up', source='csv', description='x',
                          category='made-up')
    problems = validate(t, today=date(2026, 12, 7))
    assert len(problems) == 3
    assert t.category == 'other'
