"""
The one standardized transaction format every source (SMS, CSV, PDF,
AI fallback) produces, plus validation.

Rule: never invent data. A field we could not read stays None.
"""

import hashlib
import re
from dataclasses import dataclass, field, asdict
from datetime import date, time, timedelta
from typing import Optional, List

DIRECTIONS = ('debit', 'credit')

PAYMENT_METHODS = (
    'upi', 'card', 'neft', 'imps', 'rtgs', 'atm', 'netbanking',
    'wallet', 'autopay', 'cheque', 'cash',
)

COUNTERPARTY_TYPES = ('merchant', 'gateway', 'person', 'bank', 'unknown')

# Slugs are stable keys (budgets are stored against them); the app maps
# them to display labels like "Food & Dining".
CATEGORIES = (
    'shopping', 'food', 'transport', 'entertainment', 'bills', 'health',
    'education', 'travel', 'groceries', 'transfers', 'income', 'other',
)

CATEGORY_LABELS = {
    'shopping': 'Shopping',
    'food': 'Food & Dining',
    'transport': 'Transportation',
    'entertainment': 'Entertainment',
    'bills': 'Bills & Utilities',
    'health': 'Healthcare',
    'education': 'Education',
    'travel': 'Travel',
    'groceries': 'Groceries',
    'transfers': 'Transfers',
    'income': 'Income',
    'other': 'Other',
}

MAX_AMOUNT = 10_000_000  # 1 crore — anything above is almost surely a parse error
MAX_AGE_DAYS = 3 * 365


@dataclass
class ParsedTransaction:
    # --- extraction ---
    amount: float
    transaction_date: date
    direction: str
    source: str                                  # sms | csv | pdf
    description: str                             # original narration / SMS text
    merchant_raw: Optional[str] = None           # counterparty text exactly as found
    currency: Optional[str] = None
    transaction_time: Optional[time] = None
    payment_method: Optional[str] = None
    reference_id: Optional[str] = None
    account_masked: Optional[str] = None
    extraction_method: str = 'rules'             # rules | ai
    extraction_confidence: float = 0.0
    date_source: str = 'text'                    # text | received
    # extraction hints for the normalizer (not persisted)
    vpa: Optional[str] = None
    counterparty_hint: Optional[str] = None      # person | merchant | None

    # --- normalization (merchants.normalize) ---
    merchant: Optional[str] = None               # display name, e.g. "Amazon"
    merchant_key: Optional[str] = None           # stable slug, e.g. "amazon"
    counterparty_type: str = 'unknown'
    default_category: Optional[str] = None       # from alias map, if known
    merchant_match_method: Optional[str] = None  # bank_rule|alias|alias_vpa|alias_description|ambiguous|fuzzy|person|gateway|text|none
    merchant_confidence: float = 0.0             # how sure we are about WHO the counterparty is

    # --- balance printed next to the transaction (SMS "Avl Bal", statement column) ---
    balance_after: Optional[float] = None

    # --- categorization (categorize.categorize_batch) ---
    category: Optional[str] = None
    category_confidence: float = 0.0
    category_source: Optional[str] = None        # user|alias|cache|keyword|ai|rule|pending

    errors: List[str] = field(default_factory=list)

    @property
    def display_name(self) -> str:
        """What goes into raw_text. Falls back to the source text — never made up."""
        if self.merchant:
            return self.merchant
        if self.merchant_raw:
            return self.merchant_raw.strip()[:60]
        return self.description.strip()[:60]

    def to_dict(self) -> dict:
        d = asdict(self)
        d['transaction_date'] = self.transaction_date.isoformat()
        d['transaction_time'] = self.transaction_time.isoformat() if self.transaction_time else None
        for k in ('errors', 'vpa', 'counterparty_hint', 'default_category'):
            d.pop(k, None)
        return d


def fingerprint_base(txn: ParsedTransaction) -> str:
    """
    Dedup identity: normalized merchant + amount + date + direction. Because the
    merchant is normalized, the SMS and the statement line for one purchase
    produce the same value. The importer appends '#<n>' (occurrence within the
    batch) so genuine identical same-day purchases are kept.
    """
    identity = txn.merchant_key or re.sub(r'[^a-z0-9]+', ' ', txn.display_name.lower()).strip()
    raw = f'{identity}|{txn.amount:.2f}|{txn.transaction_date.isoformat()}|{txn.direction}'
    return hashlib.sha256(raw.encode('utf-8')).hexdigest()


def validate(txn: ParsedTransaction, today: Optional[date] = None) -> List[str]:
    """
    Returns a list of problems; empty list == valid. Also coerces an
    unknown category to 'other' (confidence 0) rather than rejecting the row.
    """
    today = today or date.today()
    problems: List[str] = []

    if not isinstance(txn.amount, (int, float)) or txn.amount <= 0:
        problems.append('amount must be positive')
    elif txn.amount > MAX_AMOUNT:
        problems.append('amount implausibly large')

    if not isinstance(txn.transaction_date, date):
        problems.append('missing date')
    else:
        if txn.transaction_date > today + timedelta(days=1):
            problems.append('date is in the future')
        if txn.transaction_date < today - timedelta(days=MAX_AGE_DAYS):
            problems.append('date is too old')

    if txn.direction not in DIRECTIONS:
        problems.append('invalid direction')

    if txn.payment_method is not None and txn.payment_method not in PAYMENT_METHODS:
        txn.payment_method = None

    if txn.counterparty_type not in COUNTERPARTY_TYPES:
        txn.counterparty_type = 'unknown'

    if txn.category is not None and txn.category not in CATEGORIES:
        txn.category = 'other'
        txn.category_confidence = 0.0

    if not 0.0 <= txn.category_confidence <= 1.0:
        txn.category_confidence = max(0.0, min(1.0, txn.category_confidence))

    txn.errors = problems
    return problems
