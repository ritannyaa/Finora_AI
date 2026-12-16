"""
Rule-based extraction of one transaction from a bank / UPI / card SMS alert.

Indian bank alerts are templated, so ordered generic patterns (not per-bank
classes) cover the common formats; tests/fixtures/sms_samples.json is the
regression corpus — add a sample there whenever a new format is found.

Returns an SmsResult whose `status` is:
  ok               -> `txn` is filled
  not_transaction  -> OTP, promo, due reminder, failed/declined, future mandate
  unparsed         -> looks like a transaction but rules couldn't read it
                      (caller may use the flagged AI fallback)
"""

import re
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

from backend.pipelines.transaction import ParsedTransaction
from backend.pipelines import extract_common as ec

# Always rejected — not a completed transaction.
_REJECT_RE = re.compile(
    r'\botp\b|one[\s-]time\s+password|verification\s+code|\bcvv\b'
    r'|\b(will\s+be|to\s+be|shall\s+be)\s+(debited|deducted|charged)'
    r'|\b(has\s+requested|requested\s+money|collect\s+request|payment\s+request)\b'
    r'|\bmandate\b.*\b(created|registered|set\s*up)\b',
    re.IGNORECASE,
)

# Past-tense money-movement verbs: evidence of a real transaction.
_DEBIT_RE = re.compile(
    r'\b(debited|spent|paid|sent|withdrawn|withdrawal|purchased?|transferred|deducted|charged'
    r'|txn\s+of|transaction\s+of|thank\s+you\s+for\s+using|used\s+(?:at|for|on))\b'
    r'|\bdr\b(?!\.)',
    re.IGNORECASE,
)
_CREDIT_RE = re.compile(
    r'\b(credited|received|deposited|refund(?:ed)?|reversed|reversal|cashback\s+of)\b'
    r'|\bcr\b(?!\.)',
    re.IGNORECASE,
)
# "...credited to VPA x@y / beneficiary" describes the *other* party.
_OTHER_PARTY_CREDIT_RE = re.compile(
    r'credited\s+to\s+(?:vpa|beneficiary|payee|[a-z0-9.\-_]+@[a-z]+)',
    re.IGNORECASE,
)

# Promotional / reminder language — rejected only when no money verb is present.
_SOFT_REJECT_RE = re.compile(
    r'\b(offer|cashback\s+up\s*to|pre-?approved|apply\s+now|win\b|is\s+due|due\s+(?:date|on)|'
    r'min(?:imum)?\.?\s*(?:amt|amount)\s+due|bill\s+(?:is\s+)?generated|statement\s+(?:is\s+)?generated)',
    re.IGNORECASE,
)

_VERB_AMOUNT_RE = re.compile(
    r'\b(?:debited|credited|withdrawn|sent|paid|spent|deducted)\s+(?:by|for|with|of)?\s*'
    r'(?:₹|rs\.?|inr)?\s*(\d{1,3}(?:,\d{2,3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)(?!\d)',
    re.IGNORECASE,
)

_VPA_RE = re.compile(r'[a-z0-9.\-_]{2,}@[a-z]{2,}(?![a-z0-9.])', re.IGNORECASE)

_STOP = (
    r'(?=\s+(?:on|via|using|ref|refno|ref\.|upi|avl|avbl|available|info|is|has|dated|txn|'
    r'thru|through|bal|with|from|not\s+you|if\s+not|call|sms|-\s*\w+$)\b'
    r'|\s*[.(,;]\s|\s*[.(,;]?\s*$|\s+-\s)'
)
_CAP = r"([A-Za-z0-9&@'.*_\-/ ]{2,60}?)"
# "to Mr. RAMESH KUMAR" — an honorific means the payee is an individual.
_HONORIFIC = r'(?:mr|mrs|ms|miss|shri|smt|sri)\.?\s+'
_HONORIFIC_RE = re.compile(r'\b(?:to|from)\s+' + _HONORIFIC, re.I)

# Embedded narration: "UPI/P2A/634488889999/SURESH B Not you?"
_NARRATION_IN_SMS_RE = re.compile(
    r'\b((?:upi|imps|neft|mmt)/[\w@.\-/]+(?:\s+(?!not\b|avl\b|call\b|sms\b|on\b|ref)[A-Za-z]+){0,3})',
    re.I,
)

_DEBIT_MERCHANT_PATTERNS = [
    re.compile(r'\btrf\s+to\s+' + _CAP + _STOP, re.I),
    # ICICI: "debited for Rs 1,499.00 on 26-Nov-26; MYNTRA credited."
    re.compile(r';\s*' + _CAP + r'\s+credited\b', re.I),
    re.compile(r'\binfo[:\s-]+' + _CAP + _STOP, re.I),
    re.compile(r'\b(?:at|@)\s+' + _CAP + _STOP, re.I),
    re.compile(r'\btowards\s+' + _CAP + _STOP, re.I),
    re.compile(r'\bto\s+' + _HONORIFIC + _CAP + _STOP, re.I),
    re.compile(r'\bto\s+(?:vpa\s+)?' + _CAP + _STOP, re.I),
    re.compile(r'\bfor\s+' + _CAP + _STOP, re.I),
    # Axis card: "22-11-26 14:05:33 IST UBER INDIA Avl Limit"
    re.compile(r'\d{1,2}:\d{2}(?::\d{2})?\s*(?:IST)?\s+' + _CAP + r'(?=\s+(?:avl|not\s+you)\b|\.\s|$)', re.I),
    # ICICI card: "... on 25-Nov-26 on IRCTC."
    re.compile(r'\bon\s+(?!\d)' + _CAP + _STOP, re.I),
]
_CREDIT_MERCHANT_PATTERNS = [
    re.compile(r'\binfo[:\s-]+' + _CAP + _STOP, re.I),
    re.compile(r'\bfrom\s+(?:vpa\s+)?' + _CAP + _STOP, re.I),
    re.compile(r'\bby\s+(?!upi\b)' + _CAP + _STOP, re.I),
    re.compile(r'\b(?:refund|cashback)\s+(?:of\s+\S+\s+)?(?:from|by)\s+' + _CAP + _STOP, re.I),
]

# A capture starting with one of these is about *your* account, not the payee.
_BAD_CAPTURE_START = re.compile(
    r'^(your|you|a/c|ac\b|acct|account|card|the\s+a/c|beneficiary\s+a/c|bank\s+a/c|block|report|'
    r'dispute|xx|\*+|\d|rs\.?\s*\d|rs\b|inr\b|₹|upi\s+id|mobile|customer|date\b|ist\b)',
    re.IGNORECASE,
)


# A payment that was attempted but did not go through. Never imported as a
# transaction, but reported so a recurring payment can be marked as failed.
_FAILED_RE = re.compile(
    r'\b(failed|declined|unsuccessful|could\s+not\s+be\s+processed|insufficient\s+(funds|balance)'
    r'|bounced|dishonou?red|returned\s+unpaid)\b',
    re.IGNORECASE,
)


@dataclass
class SmsResult:
    status: str                       # ok | not_transaction | unparsed
    txn: Optional[ParsedTransaction] = None
    reason: Optional[str] = None
    # Set when reason == 'failed_payment': what the failed attempt was for
    failed_amount: Optional[float] = None
    failed_merchant_raw: Optional[str] = None
    failed_vpa: Optional[str] = None


def _direction(text: str) -> Optional[str]:
    debit = _DEBIT_RE.search(text)
    credit = None
    for m in _CREDIT_RE.finditer(text):
        if _OTHER_PARTY_CREDIT_RE.match(text, m.start()):
            continue
        credit = m
        break
    if debit and credit:
        return 'debit' if debit.start() < credit.start() else 'credit'
    if debit:
        return 'debit'
    if credit:
        return 'credit'
    return None


def _amount(text: str):
    """(value, currency) of the transaction amount, skipping balances/limits."""
    for a in ec.find_currency_amounts(text):
        if not a['is_balance']:
            return a['value'], a['currency']
    m = _VERB_AMOUNT_RE.search(text)
    if m:
        value = ec.parse_amount_str(m.group(1))
        if value and value > 0:
            currency = 'INR' if re.search(r'₹|\brs\.?|\binr\b', text, re.I) else None
            return round(value, 2), currency
    return None, None


def _merchant(text: str, direction: str) -> Optional[str]:
    patterns = _DEBIT_MERCHANT_PATTERNS if direction == 'debit' else _CREDIT_MERCHANT_PATTERNS
    for rx in patterns:
        for m in rx.finditer(text):
            cap = m.group(1).strip(" .-*/'")
            if len(cap) < 2 or _BAD_CAPTURE_START.match(cap):
                continue
            if re.search(r'a/c|\bbank\b|\bcard\b|\bac\b', cap, re.I):
                continue
            if rx.pattern.startswith(r'\binfo') or re.match(r'(?i)(upi|imps|neft|rtgs|mmt)/', cap):
                # "Info: UPI/P2M/1234/SWIGGY" is a narration — dig out the payee
                parsed = ec.parse_narration(cap)
                cap = parsed['merchant_raw'] or cap
            return cap
    narr = _NARRATION_IN_SMS_RE.search(text)
    if narr:
        parsed = ec.parse_narration(narr.group(1))
        if parsed['merchant_raw']:
            return parsed['merchant_raw']
    vpa = _VPA_RE.search(text)
    return vpa.group(0) if vpa else None


def extract_sms(text: str, received_at: Optional[datetime] = None) -> SmsResult:
    text = re.sub(r'\s+', ' ', (text or '')).strip()
    if len(text) < 10:
        return SmsResult('not_transaction', reason='too short')

    if _REJECT_RE.search(text):
        return SmsResult('not_transaction', reason='otp, request or future debit')

    if _FAILED_RE.search(text):
        amount, _ = _amount(text)
        vpa_m = _VPA_RE.search(text)
        return SmsResult(
            'not_transaction', reason='failed_payment',
            failed_amount=amount,
            failed_merchant_raw=_merchant(text, 'debit'),
            failed_vpa=vpa_m.group(0).lower() if vpa_m else None,
        )

    direction = _direction(text)
    if not direction:
        if _SOFT_REJECT_RE.search(text) or not ec.find_currency_amounts(text):
            return SmsResult('not_transaction', reason='no money-movement wording')
        return SmsResult('unparsed', reason='amount found but direction unclear')

    amount, currency = _amount(text)
    if not amount:
        return SmsResult('unparsed', reason='transaction wording but no readable amount')

    date_hit = ec.find_date(text)
    partial = ec.find_partial_date(text, received_at) if not date_hit and received_at else None
    if date_hit:
        txn_date, date_source = date_hit[0], 'text'
        txn_time = ec.find_time(text)
    elif partial:
        # "On 27-11" — day and month are in the text; year from when it arrived
        txn_date, date_source = partial, 'text'
        txn_time = ec.find_time(text)
    elif received_at:
        txn_date, date_source = received_at.date(), 'received'
        txn_time = received_at.time().replace(microsecond=0)
    else:
        return SmsResult('unparsed', reason='no date in message and no received time')

    merchant_raw = _merchant(text, direction)
    vpa_m = _VPA_RE.search(text)
    vpa = vpa_m.group(0).lower() if vpa_m else None

    upper = text.upper()
    hint = 'person' if 'P2A' in upper else ('merchant' if 'P2M' in upper else None)
    if hint is None and _HONORIFIC_RE.search(text):
        hint = 'person'

    confidence = 0.7 + (0.2 if merchant_raw else 0.0) + (0.1 if date_source == 'text' else 0.0)

    txn = ParsedTransaction(
        amount=amount,
        transaction_date=txn_date,
        direction=direction,
        source='sms',
        description=text,
        merchant_raw=merchant_raw,
        currency=currency,
        transaction_time=txn_time,
        payment_method=ec.detect_payment_method(text),
        reference_id=ec.find_reference(text),
        account_masked=ec.find_account(text),
        extraction_method='rules',
        extraction_confidence=round(min(confidence, 1.0), 2),
        date_source=date_source,
        vpa=vpa,
        counterparty_hint=hint,
        balance_after=ec.find_available_balance(text),
    )
    return SmsResult('ok', txn=txn)
