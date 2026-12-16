"""
Regression corpus for the rule-based SMS extractor. Each sample in
fixtures/sms_samples.json lists only the fields it asserts.
Run with `-s` to see the per-field accuracy table.
"""
import json
import os
from collections import Counter
from datetime import datetime

import pytest

from backend.pipelines.extract_sms import extract_sms
from backend.pipelines import merchants

FIXTURE = os.path.join(os.path.dirname(__file__), 'fixtures', 'sms_samples.json')
SAMPLES = json.load(open(FIXTURE, encoding='utf-8'))
RECEIVED_AT = datetime(2026, 12, 7, 10, 30, 0)


def _actual(result):
    t = result.txn
    merchants.apply(t)
    return {
        'amount': t.amount,
        'direction': t.direction,
        'date': t.transaction_date.isoformat(),
        'merchant': t.merchant,
        'counterparty_type': t.counterparty_type,
        'payment_method': t.payment_method,
        'reference_id': t.reference_id,
        'account': t.account_masked,
        'currency': t.currency,
        'date_source': t.date_source,
    }


@pytest.mark.parametrize('sample', SAMPLES, ids=[s['text'][:40] for s in SAMPLES])
def test_sms_sample(sample):
    result = extract_sms(sample['text'], received_at=RECEIVED_AT)
    assert result.status == sample['status'], result.reason
    if result.status != 'ok':
        return
    actual = _actual(result)
    for field, expected in sample.items():
        if field in ('text', 'status'):
            continue
        assert actual[field] == expected, f'{field}: got {actual[field]!r}, expected {expected!r}'


def test_field_accuracy_report():
    """Prints per-field accuracy across the corpus (always passes; see -s output)."""
    hits, totals = Counter(), Counter()
    for s in SAMPLES:
        r = extract_sms(s['text'], received_at=RECEIVED_AT)
        totals['status'] += 1
        hits['status'] += r.status == s['status']
        if r.status != 'ok' or s['status'] != 'ok':
            continue
        actual = _actual(r)
        for field, expected in s.items():
            if field in ('text', 'status'):
                continue
            totals[field] += 1
            hits[field] += actual[field] == expected
    print('\nSMS extraction accuracy:')
    for field in totals:
        print(f'  {field:<18} {hits[field]:>3}/{totals[field]:<3} {100 * hits[field] / totals[field]:5.1f}%')
