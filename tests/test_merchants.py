import pytest

from backend.pipelines.merchants import normalize


@pytest.mark.parametrize('raw', ['AMAZON PAY', 'AMAZON INDIA', 'amzn mktp in', 'AMAZON.IN PURCHASE', 'Amazon@India'])
def test_amazon_aliases(raw):
    n = normalize(raw)
    assert (n.merchant, n.merchant_key, n.counterparty_type) == ('Amazon', 'amazon', 'merchant')


def test_longest_alias_wins():
    assert normalize('SWIGGY INSTAMART BLR').merchant_key == 'swiggyinstamart'
    assert normalize('AMAZON PRIME VIDEO').merchant_key == 'amazonprime'


def test_gateway_prefix_is_stripped():
    assert normalize('RAZORPAY*SWIGGY').merchant == 'Swiggy'
    assert normalize(None, vpa='swiggy.payu@hdfcbank').merchant == 'Swiggy'


def test_gateway_only():
    n = normalize('paytmqr2810050501@paytm', vpa='paytmqr2810050501@paytm', payment_method='upi')
    assert (n.counterparty_type, n.merchant) == ('gateway', 'Paytm')


def test_wallet_in_description_does_not_override_payee():
    n = normalize('Chai Point Cafe', description='Paid Rs.45 to Chai Point Cafe using PhonePe', payment_method='upi')
    assert (n.merchant, n.counterparty_type) == ('Chai Point Cafe', 'merchant')


def test_people():
    assert normalize('9876543210@ybl', vpa='9876543210@ybl', payment_method='upi').counterparty_type == 'person'
    assert normalize('RAMESH KUMAR', payment_method='upi').counterparty_type == 'person'
    n = normalize('SURESH B', counterparty_hint='person')
    assert (n.counterparty_type, n.default_category) == ('person', 'transfers')


def test_no_false_fuzzy_match():
    assert normalize('COCA COLA DISTRIBUTORS').merchant_key != 'ola'
    assert normalize('SWIGY ORDER').merchant_key == 'swiggy'  # typo tolerated


def test_bank_entries():
    assert normalize('ATM WDL SBI MG ROAD').merchant_key == 'atm_withdrawal'
    assert normalize('PAYMENT RECEIVED - THANK YOU').merchant_key == 'card_payment'
    assert normalize('SALARY CREDIT NEFT').default_category == 'income'


def test_unknown_keeps_source_text():
    n = normalize('SHARMA GENERAL STORES')
    assert (n.merchant, n.counterparty_type, n.default_category) == ('Sharma General Stores', 'merchant', None)
    assert normalize(None).merchant is None


# --- identity method + confidence -------------------------------------------

from backend.pipelines import merchants as _m  # noqa: E402


@pytest.mark.parametrize('kwargs, method, min_conf, max_conf', [
    (dict(merchant_raw='ATM WDL SBI'), 'bank_rule', 0.95, 1.0),
    (dict(merchant_raw='SWIGGY'), 'alias', 0.9, 1.0),
    (dict(merchant_raw=None, vpa='swiggy.payu@hdfcbank'), 'alias_vpa', 0.85, 0.95),
    (dict(merchant_raw=None, description='Rs.200 spent at NETFLIX on card'), 'alias_description', 0.7, 0.8),
    (dict(merchant_raw='SWIGY ORDER'), 'fuzzy', 0.65, 0.75),
    (dict(merchant_raw='9876543210@ybl', vpa='9876543210@ybl', payment_method='upi'), 'person', 0.8, 0.9),
    (dict(merchant_raw='RAMESH KUMAR', payment_method='upi'), 'person', 0.55, 0.65),
    (dict(merchant_raw='paytmqr2810050501@paytm', vpa='paytmqr2810050501@paytm', payment_method='upi'), 'gateway', 0.3, 0.45),
    (dict(merchant_raw='SHARMA GENERAL STORES'), 'text', 0.5, 0.5),
    (dict(merchant_raw='QZXV'), 'text', 0.3, 0.3),
    (dict(merchant_raw=None), 'none', 0.0, 0.0),
])
def test_match_method_and_confidence(kwargs, method, min_conf, max_conf):
    raw = kwargs.pop('merchant_raw')
    n = normalize(raw, **kwargs)
    assert n.match_method == method
    assert min_conf <= n.confidence <= max_conf


def test_two_merchants_in_free_text_is_ambiguous():
    n = normalize(None, description='Refund from ZOMATO for SWIGGY order')
    assert n.match_method == 'ambiguous'
    assert n.confidence < 0.5


def test_longer_alias_of_same_brand_is_not_ambiguous():
    n = normalize(None, description='Paid via SWIGGY INSTAMART')
    assert n.match_method == 'alias_description'


def test_fuzzy_refuses_when_two_merchants_are_equally_close(monkeypatch):
    a = _m.Alias('alphamart', 'Alphamart', 'merchant', 'groceries', ['alphamart'])
    b = _m.Alias('alphamort', 'Alphamort', 'merchant', 'shopping', ['alphamort'])
    monkeypatch.setattr(_m, '_FUZZY_CHOICES', {'alphamart': a, 'alphamort': b})
    assert _m._fuzzy_match('alphamxrt') is None          # equidistant -> no guess
    assert _m._fuzzy_match('alphamart').key == 'alphamart'  # exact still wins clearly


def test_apply_copies_identity_fields():
    from datetime import date
    from backend.pipelines.transaction import ParsedTransaction
    t = ParsedTransaction(amount=10, transaction_date=date(2026, 12, 1), direction='debit',
                          source='sms', description='x', merchant_raw='SWIGGY')
    _m.apply(t)
    assert (t.merchant_match_method, t.merchant_confidence) == ('alias', 0.95)
