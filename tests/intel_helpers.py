"""Shared builders and a fake-database installer for the intelligence feature tests."""

from datetime import date, timedelta

from tests.fake_supabase import FakeSupabase


def install_fake_db(monkeypatch) -> FakeSupabase:
    """Point every module the intelligence features touch at one in-memory DB."""
    import db_client
    from backend.services import budget_coach, subscription_killer
    fake = FakeSupabase()
    monkeypatch.setattr(db_client, 'supabase', fake, raising=False)
    monkeypatch.setattr(budget_coach, 'supabase', fake)
    monkeypatch.setattr(subscription_killer, 'supabase', fake)
    return fake


def tx(id, amount, d, category='food', direction='debit', key=None, raw=None, user='u1', **extra):
    return {'id': id, 'user_id': user, 'amount': amount, 'transaction_date': d.isoformat(), 'category': category,
            'direction': direction, 'merchant_key': key, 'raw_text': raw or key or id, **extra}


def daily_spend(today, days, amount=500.0, category='food', key='swiggy', user='u1', prefix='d'):
    """One debit per day for the `days` days before today."""
    return [tx(f'{prefix}{i}', amount, today - timedelta(days=i), category, key=key, user=user)
            for i in range(1, days + 1)]


def salary_rows(today, months=4, day=1, amount=60000.0, user='u1'):
    out = []
    first = today.replace(day=1)
    for m in range(0, months):
        y, mo = first.year, first.month - m
        while mo <= 0:
            mo += 12
            y -= 1
        d = date(y, mo, day)
        if d <= today:
            out.append(tx(f'sal{m}', amount, d, 'income', 'credit', key='salary', user=user))
    return out


RENT = {'id': 's-rent', 'merchant': 'suresh b', 'merchant_key': 'person:suresh_b', 'estimated_amount': 18000,
        'interval_type': 'monthly', 'confidence': 0.55, 'user_status': 'confirmed', 'kind': 'bill',
        'last_seen': '2026-11-20', 'next_expected_date': '2026-12-20', 'is_cancelled': False}
