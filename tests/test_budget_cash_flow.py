from datetime import date

from backend.services.budget_coach import (
    aggregate_spending, compute_cash_flow, counted_debit, detect_income, resolve_balance, upcoming_bills,
)

TODAY = date(2026, 12, 10)


def _tx(id, amount, day, category='food', direction='debit', key=None, raw=None, **extra):
    return {'id': id, 'amount': amount, 'transaction_date': f'2026-12-{day:02d}', 'category': category,
            'direction': direction, 'merchant_key': key, 'raw_text': raw or key or id, **extra}


NETFLIX = {'id': 's1', 'merchant': 'netflix', 'merchant_key': 'netflix', 'estimated_amount': 649,
           'interval_type': 'monthly', 'confidence': 0.95, 'user_status': 'detected',
           'last_seen': '2026-11-05', 'next_expected_date': '2026-12-05', 'kind': 'subscription'}
RENT = {'id': 's2', 'merchant': 'suresh b', 'merchant_key': 'person:suresh_b', 'estimated_amount': 18000,
        'interval_type': 'monthly', 'confidence': 0.55, 'user_status': 'confirmed',
        'last_seen': '2026-11-20', 'next_expected_date': '2026-12-20', 'kind': 'bill'}
MAYBE = {'id': 's3', 'merchant': 'zen yoga', 'merchant_key': 'zen', 'estimated_amount': 999,
         'interval_type': 'monthly', 'confidence': 0.6, 'user_status': 'detected',
         'last_seen': '2026-11-25', 'next_expected_date': '2026-12-25'}


# --- spending without double counting ------------------------------------------

def test_card_bill_payment_savings_transfer_and_pending_duplicate_are_not_spending():
    rows = [
        _tx('a', 500, 2),
        _tx('b', 12000, 3, category='transfers', key='card_payment'),
        _tx('c', 2000, 4, category='transfers'),                                   # reconciled savings transfer
        _tx('d', 500, 2, duplicate_of='a', review_status='pending'),               # unresolved duplicate
        _tx('e', 300, 6, duplicate_of='a', review_status='confirmed'),             # user kept it
        _tx('f', 900, 7, category='income', direction='credit'),
    ]
    assert [r['id'] for r in rows if counted_debit(r, {'c'})] == ['a', 'e']
    assert aggregate_spending(rows, {'c'}) == {'food': 800.0}


def test_linked_refunds_are_netted_against_their_category():
    rows = [_tx('p', 1200, 2, category='shopping'),
            _tx('r', 300, 8, category='income', direction='credit', refund_of='p'),
            _tx('r2', 100, 9, category='other', direction='credit', refund_of='old')]
    spent = aggregate_spending(rows, set(), origin_categories={'old': 'shopping'})
    assert spent == {'shopping': 800.0}


def test_refund_never_makes_spending_negative():
    rows = [_tx('p', 100, 2, category='shopping'),
            _tx('r', 300, 8, direction='credit', refund_of='x')]
    assert aggregate_spending(rows, set(), {'x': 'shopping'}) == {'shopping': 0.0}


# --- income timing -------------------------------------------------------------------

def _salary(month, day, amount=60000):
    return {'amount': amount, 'direction': 'credit', 'category': 'income', 'merchant_key': 'salary',
            'transaction_date': f'2026-{month:02d}-{day:02d}'}


def test_detects_pay_day_and_amount_from_salary_credits():
    inc = detect_income([_salary(9, 1), _salary(10, 1), _salary(11, 2), _salary(12, 1)], {}, TODAY)
    assert inc['pay_day'] == 1 and inc['pay_day_source'] == 'detected'
    assert inc['expected_amount'] == 60000 and inc['source'] == 'detected'
    assert inc['received_this_month'] == 60000
    assert inc['next_income_date'] == '2027-01-01'


def test_profile_pay_day_overrides_and_income_falls_back_to_profile():
    inc = detect_income([], {'pay_day': 25, 'monthly_income': 50000}, TODAY)
    assert inc['pay_day'] == 25 and inc['pay_day_source'] == 'profile'
    assert inc['expected_amount'] == 50000 and inc['source'] == 'profile'
    assert inc['next_income_date'] == '2026-12-25'


def test_no_income_information_invents_nothing():
    inc = detect_income([], {}, TODAY)
    assert inc['expected_amount'] is None and inc['next_income_date'] is None


def test_pay_day_clamped_to_short_month():
    inc = detect_income([], {'pay_day': 31}, date(2027, 2, 3))
    assert inc['next_income_date'] == '2027-02-28'


# --- upcoming bills ---------------------------------------------------------------------

def test_paid_bill_is_not_also_upcoming():
    paid = [_tx('n', 649, 5, category='entertainment', key='netflix')]
    bills = upcoming_bills([NETFLIX], paid, TODAY, date(2026, 12, 31))
    assert bills == []


def test_unpaid_bill_within_grace_is_due_and_unconfirmed_ones_are_ignored():
    bills = upcoming_bills([NETFLIX, RENT, MAYBE], [], TODAY, date(2026, 12, 31))
    assert [(b['name'], b['status']) for b in bills] == [('Netflix', 'due'), ('Suresh B', 'upcoming')]


# --- balance ------------------------------------------------------------------------

def test_balance_rolls_forward_and_manual_wins_when_newer():
    bal_rows = [{'account_masked': 'XX12', 'balance_after': 40000, 'transaction_date': '2026-12-05'},
                {'account_masked': 'XX12', 'balance_after': 42000, 'transaction_date': '2026-12-03'}]
    later = [{'amount': 1000, 'direction': 'debit', 'account_masked': 'XX12', 'transaction_date': '2026-12-07'},
             {'amount': 500, 'direction': 'credit', 'account_masked': 'XX12', 'transaction_date': '2026-12-08'}]
    b = resolve_balance(bal_rows, later, {}, TODAY)
    assert (b['amount'], b['as_of'], b['source'], b['stale']) == (39500, '2026-12-05', 'transactions', False)
    m = resolve_balance(bal_rows, later, {'manual_balance': 30000, 'manual_balance_at': '2026-12-07T09:00:00'}, TODAY)
    assert (m['amount'], m['source']) == (30500, 'manual')
    assert resolve_balance([], [], {}, TODAY) is None


# --- cash flow --------------------------------------------------------------------------

MONTH = [
    _tx('n', 649, 5, category='entertainment', key='netflix'),
    _tx('g', 3000, 6, category='groceries', key='dmart'),
    _tx('cc', 15000, 7, category='transfers', key='card_payment'),
]


def test_income_basis_counts_each_rupee_once():
    cf = compute_cash_flow(today=TODAY, month_rows=MONTH, excluded_ids=set(),
                           income={'expected_amount': 60000, 'next_income_date': '2027-01-01'},
                           subs=[NETFLIX, RENT, MAYBE], balance=None, emergency_buffer=5000)
    assert cf['basis'] == 'income'
    assert (cf['fixed_paid'], cf['fixed_upcoming'], cf['variable_spent']) == (649, 18000, 3000)
    assert cf['disposable'] == 60000 - 649 - 18000 - 3000 - 5000
    assert cf['days_remaining'] == 22 and cf['safe_daily'] == round(cf['disposable'] / 22, 2)
    assert cf['buffer_configured'] and cf['shortfall'] == 0


def test_balance_basis_runs_to_next_pay_day():
    cf = compute_cash_flow(today=TODAY, month_rows=MONTH, excluded_ids=set(),
                           income={'expected_amount': 60000, 'next_income_date': '2026-12-25'},
                           subs=[RENT], balance={'amount': 25000, 'as_of': '2026-12-09', 'stale': False},
                           emergency_buffer=None)
    assert cf['basis'] == 'balance' and cf['period_end'] == '2026-12-24'
    assert cf['disposable'] == 25000 - 18000
    assert cf['buffer_configured'] is False and cf['emergency_buffer'] == 0


def test_shortfall_reported_and_safe_daily_never_negative():
    cf = compute_cash_flow(today=TODAY, month_rows=[], excluded_ids=set(), income={},
                           subs=[RENT], balance={'amount': 10000, 'as_of': '2026-12-09', 'stale': False},
                           emergency_buffer=2000)
    assert cf['disposable'] == 0 and cf['safe_daily'] == 0 and cf['shortfall'] == 10000


def test_without_income_or_balance_no_number_is_made_up():
    cf = compute_cash_flow(today=TODAY, month_rows=MONTH, excluded_ids=set(), income={},
                           subs=[], balance=None, emergency_buffer=None)
    assert cf['basis'] is None and cf['disposable'] is None and cf['safe_daily'] is None
