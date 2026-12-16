"""Review inbox → rename merchant, end to end against the in-memory DB."""

import pytest
from fastapi import HTTPException

from backend.pipelines import categorize
from backend.routes import transactions as tr
from tests.fake_supabase import FakeSupabase


@pytest.fixture
def db(monkeypatch):
    fake = FakeSupabase()
    monkeypatch.setattr(tr, 'supabase', fake)
    monkeypatch.setattr(categorize, '_db', lambda: fake)
    row = {'user_id': 'u', 'merchant_key': 'xqz_trdrs', 'raw_text': 'Pos Xqz Trdrs',
           'review_status': 'pending', 'review_reasons': ['unknown_merchant'], 'duplicate_of': None}
    fake.tables['raw_transactions'] = [
        {**row, 'id': 't1'},
        {**row, 'id': 't2'},                                                     # same merchant, older import
        {**row, 'id': 't3', 'merchant_key': 'other', 'raw_text': 'Other Shop'},
        {**row, 'id': 'x', 'user_id': 'someone_else'},
    ]
    return fake


def _rows(db):
    return {r['id']: r for r in db.tables['raw_transactions']}


def test_rename_applies_to_merchant_clears_flags_and_is_remembered(db):
    out = tr.review_transaction('t1', tr.ReviewAction(action='correct', merchant_name='  Corner   Bakery '),
                                user={'id': 'u'})
    assert out['review_status'] == 'corrected' and out['merchant_name'] == 'Corner Bakery'
    rows = _rows(db)
    assert rows['t1']['raw_text'] == rows['t2']['raw_text'] == 'Corner Bakery'
    assert rows['t2']['review_status'] == 'corrected' and rows['t2']['review_reasons'] == []
    assert rows['t3']['raw_text'] == 'Other Shop'                     # other merchant untouched
    assert rows['x']['raw_text'] == 'Pos Xqz Trdrs'                   # other user untouched
    override = db.tables['user_category_overrides'][0]
    assert override['display_name'] == 'Corner Bakery' and 'category' not in override
    assert categorize.load_overrides('u', ['xqz_trdrs']) == {}        # a rename sets no category


def test_rename_only_this_row(db):
    tr.review_transaction('t1', tr.ReviewAction(action='correct', merchant_name='Corner Bakery',
                                                apply_to_merchant=False), user={'id': 'u'})
    rows = _rows(db)
    assert rows['t1']['raw_text'] == 'Corner Bakery' and rows['t2']['raw_text'] == 'Pos Xqz Trdrs'
    assert 'user_category_overrides' not in db.tables


def test_blank_name_rejected(db):
    with pytest.raises(HTTPException) as e:
        tr.review_transaction('t1', tr.ReviewAction(action='correct', merchant_name='   '), user={'id': 'u'})
    assert e.value.status_code == 400
    assert _rows(db)['t1']['raw_text'] == 'Pos Xqz Trdrs'
