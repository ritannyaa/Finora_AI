import os
from datetime import date

from backend.pipelines.extract_statement import extract_csv, extract_pdf
from backend.pipelines import merchants

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _read(rel):
    with open(os.path.join(ROOT, rel), 'rb') as f:
        return f.read()


def test_sample_bank_csv_withdrawal_deposit_columns():
    r = extract_csv(_read('data/samples/bank_statement_july_2026.csv'))
    assert len(r.txns) == 31 and r.skipped == 0
    salary = [t for t in r.txns if 'SALARY' in t.description]
    assert len(salary) == 2 and all(t.direction == 'credit' for t in salary)
    swiggy = r.txns[1]
    assert (swiggy.amount, swiggy.direction, swiggy.transaction_date) == (420.0, 'debit', date(2026, 6, 3))
    assert swiggy.extraction_confidence >= 0.9


def test_sample_card_pdf_payment_is_credit():
    r = extract_pdf(_read('data/samples/credit_card_statement_july_2026.pdf'))
    assert r.is_card_statement
    assert len(r.txns) == 8
    payment = r.txns[-1]
    assert payment.direction == 'credit' and payment.amount == 5000.0
    assert all(t.direction == 'debit' for t in r.txns[:-1])
    assert all(t.currency == 'INR' for t in r.txns)


def test_simple_positive_amount_csv_is_spend_list():
    r = extract_csv(b'date,description,amount\n2026-03-10,Swiggy,350\n2026-03-11,Uber,150\n')
    assert [t.direction for t in r.txns] == ['debit', 'debit']
    assert r.txns[0].extraction_confidence == 0.6  # direction assumed, not stated


def test_preamble_header_drcr_column_and_narrations():
    csv = (
        b'HDFC BANK LTD\n'
        b'Account No : XXXXXXXX4567,Statement From : 01/11/2026 To : 30/11/2026\n'
        b'\n'
        b'Date,Narration,Chq./Ref.No.,Value Dt,Amount (INR),Dr/Cr,Closing Balance\n'
        b'01/11/26,UPI-SWIGGY-swiggy@icici-ICIC0000001-634412345678-Payment,0000634412345678,01/11/26,"1,250.00",DR,"48,750.00"\n'
        b'02/11/26,UPI/P2A/634412345679/RAMESH KUMAR/SBIN/ramesh@oksbi,0000634412345679,02/11/26,500.00,CR,"49,250.00"\n'
        b'03/11/26,POS 416021XXXXXX1234 DECATHLON SPORTS,,03/11/26,999.00,DR,"48,251.00"\n'
    )
    r = extract_csv(csv)
    assert len(r.txns) == 3
    a, b, c = r.txns
    assert (a.direction, a.amount, a.payment_method) == ('debit', 1250.0, 'upi')
    assert a.reference_id == '0000634412345678'
    assert a.account_masked == 'XX4567'
    assert a.currency == 'INR'
    assert b.direction == 'credit'
    for t in r.txns:
        merchants.apply(t)
    assert a.merchant == 'Swiggy'
    assert (b.counterparty_type, b.merchant) == ('person', 'Ramesh Kumar')
    assert (c.merchant, c.payment_method) == ('Decathlon', 'card')


def test_balance_delta_decides_direction_when_no_marker():
    csv = (
        b'Txn Date,Description,Amount,Balance\n'
        b'01-11-2026,OPENING,0.00,"10,000.00"\n'
        b'02-11-2026,NEFT CR ACME PAYROLL,"5,000.00","15,000.00"\n'
        b'03-11-2026,BIGBASKET,800.00,"14,200.00"\n'
    )
    r = extract_csv(csv)
    dirs = {t.description: t.direction for t in r.txns}
    assert dirs['NEFT CR ACME PAYROLL'] == 'credit'
    assert dirs['BIGBASKET'] == 'debit'


def test_unrecognized_csv_returns_nothing_for_ai_fallback():
    r = extract_csv(b'foo,bar\n1,2\n')
    assert r.txns == [] and r.raw_text
