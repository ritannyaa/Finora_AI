"""
Shared regex helpers used by every rule-based extractor: amounts, dates,
times, reference IDs, masked accounts, payment method, and bank narration
parsing (UPI/NEFT/IMPS/POS strings found in statements).

Pure functions, no I/O.
"""

import re
from datetime import date, time, datetime
from typing import Optional, List, Tuple, Dict

# ------------------------------------------------------------
# Amounts
# ------------------------------------------------------------

_NUM = r'(\d{1,3}(?:,\d{2,3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)'
CURRENCY_AMOUNT_RE = re.compile(
    r'(?:(₹|rs\.?|inr)\s*' + _NUM + r')|(?:' + _NUM + r'\s*(inr|rs\.?)(?![a-z]))',
    re.IGNORECASE,
)

# An amount preceded by one of these is a balance / limit, not the spend.
_BALANCE_CONTEXT_RE = re.compile(
    r'(avl\.?\s*bal|avbl\.?\s*bal|available\s*bal|a/c\s*bal|\bbal(ance)?\b|limit|avl\.?\s*lmt|'
    r'total\s*(amount\s*)?due|min(imum)?\.?\s*(amount\s*)?due|outstanding|closing|opening)'
    r'[^0-9]{0,18}$',
    re.IGNORECASE,
)


def parse_amount_str(raw: str) -> Optional[float]:
    """'1,299.00' -> 1299.0, '(500.00)' -> -500.0, '-5000' -> -5000.0, '' -> None."""
    if raw is None:
        return None
    s = str(raw).strip()
    if not s:
        return None
    negative = s.startswith('-') or (s.startswith('(') and s.endswith(')'))
    s = re.sub(r'(?i)\b(cr|dr)\b\.?', '', s)
    s = re.sub(r'(?i)(₹|rs\.?|inr)', '', s)
    s = re.sub(r'[^\d.]', '', s)
    if not s or s.count('.') > 1:
        return None
    try:
        value = float(s)
    except ValueError:
        return None
    return -value if negative else value


# Account balance after the transaction. Deliberately excludes credit "limit",
# "due" and "outstanding" amounts — those are not money the user has.
_AVAILABLE_BALANCE_RE = re.compile(
    r'(?:avl\.?|avbl\.?|available|a/c|acct?\.?|clear|net\s+avl\.?|updated)?\s*bal(?:ance)?\b'
    r'(?:\s*(?:is|:|-|of|now|after\s+txn))*\s*(?:₹|rs\.?|inr)?\s*'
    r'(-?\d{1,3}(?:,\d{2,3})+(?:\.\d{1,2})?|-?\d+(?:\.\d{1,2})?)',
    re.IGNORECASE,
)
_NOT_BALANCE_RE = re.compile(r'limit|lmt|due|outstanding', re.IGNORECASE)


def find_available_balance(text: str) -> Optional[float]:
    """The 'Avl Bal Rs.X' figure in a bank alert, or None. Never a card limit or a due amount."""
    for m in _AVAILABLE_BALANCE_RE.finditer(text or ''):
        before = (text or '')[max(0, m.start() - 12):m.start()]
        if _NOT_BALANCE_RE.search(before) or _NOT_BALANCE_RE.search(m.group(0)):
            continue
        value = parse_amount_str(m.group(1).lstrip('-'))
        if value is None:
            continue
        return round(-value if m.group(1).startswith('-') else value, 2)
    return None


def find_currency_amounts(text: str) -> List[Dict]:
    """All currency-tagged amounts, each flagged if it looks like a balance/limit."""
    found = []
    for m in CURRENCY_AMOUNT_RE.finditer(text):
        num = m.group(2) or m.group(3)
        cur = m.group(1) or m.group(4)
        value = parse_amount_str(num)
        if value is None or value <= 0:
            continue
        before = text[max(0, m.start() - 30):m.start()]
        found.append({
            'value': round(value, 2),
            'start': m.start(),
            'end': m.end(),
            'currency': 'INR' if cur else None,
            'is_balance': bool(_BALANCE_CONTEXT_RE.search(before)),
        })
    return found


# ------------------------------------------------------------
# Dates & times
# ------------------------------------------------------------

_MONTHS = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
    'jul': 7, 'aug': 8, 'sep': 9, 'sept': 9, 'oct': 10, 'nov': 11, 'dec': 12,
}
_MON = r'(jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]*'

_DATE_PATTERNS = [
    # 2026-07-06
    ('ymd', re.compile(r'(?<!\d)(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?!\d)')),
    # 06-Jul-26, 06 Jul 2026, 06Jul26, 6-JUL-2026, 06 July, 2026
    ('dmony', re.compile(r'(?<!\d)(\d{1,2})[\s\-/.]?' + _MON + r'[\s\-/.,]*(\d{4}|\d{2})(?!\d)', re.IGNORECASE)),
    # 06-07-2026, 06/07/26, 06.07.2026 (Indian day-first)
    ('dmy', re.compile(r'(?<!\d)(\d{1,2})[-/.](\d{1,2})[-/.](\d{4}|\d{2})(?!\d)')),
]


def _year(y: str) -> int:
    n = int(y)
    return n + 2000 if n < 100 else n


def _safe_date(y: int, m: int, d: int) -> Optional[date]:
    try:
        return date(y, m, d)
    except ValueError:
        return None


def find_date(text: str) -> Optional[Tuple[date, int, int]]:
    """First recognizable date in the text -> (date, start, end), or None."""
    best = None
    for kind, rx in _DATE_PATTERNS:
        for m in rx.finditer(text):
            if kind == 'ymd':
                d = _safe_date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
            elif kind == 'dmony':
                mon = _MONTHS.get(m.group(2).lower()[:3])
                d = _safe_date(_year(m.group(3)), mon, int(m.group(1))) if mon else None
            else:
                d = _safe_date(_year(m.group(3)), int(m.group(2)), int(m.group(1)))
            if d and (best is None or m.start() < best[1]):
                best = (d, m.start(), m.end())
            if d:
                break  # first valid match of this pattern is enough
    return best


_PARTIAL_DATE_RE = re.compile(
    r'\bon\s+(\d{1,2})[-/ ](\d{1,2}|' + _MON + r')(?![-/]\d|\d)', re.IGNORECASE,
)


def find_partial_date(text: str, reference: datetime) -> Optional[date]:
    """'on 27-11' / 'on 27 Nov' (no year): the most recent such date on or
    before `reference` (the SMS received time)."""
    m = _PARTIAL_DATE_RE.search(text)
    if not m:
        return None
    day = int(m.group(1))
    mon_raw = m.group(2)
    month = int(mon_raw) if mon_raw.isdigit() else _MONTHS.get(mon_raw.lower()[:3])
    if not month:
        return None
    ref = reference.date()
    d = _safe_date(ref.year, month, day)
    if d and d > ref:
        d = _safe_date(ref.year - 1, month, day)
    return d


def find_all_dates(text: str) -> set:
    """Every full date that appears anywhere in the text."""
    out = set()
    for line in (text or '').splitlines():
        rest = line
        while rest:
            hit = find_date(rest)
            if not hit:
                break
            out.add(hit[0])
            rest = rest[hit[2]:]
    return out


def find_all_amounts(text: str) -> set:
    """Every number in the text, normalized to 2dp ('1,299.00' and '1299' -> 1299.0)."""
    out = set()
    for m in re.finditer(r'\d[\d,]*(?:\.\d+)?', text or ''):
        v = parse_amount_str(m.group(0))
        if v is not None:
            out.add(round(abs(v), 2))
    return out


def parse_date_str(raw: str) -> Optional[date]:
    """Parse a standalone date cell (CSV/PDF column)."""
    if not raw:
        return None
    hit = find_date(str(raw).strip())
    return hit[0] if hit else None


_TIME_RE = re.compile(r'(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?::([0-5]\d))?\s*(am|pm)?(?![\d:])', re.IGNORECASE)


def find_time(text: str) -> Optional[time]:
    m = _TIME_RE.search(text)
    if not m:
        return None
    h, mi, s = int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)
    ampm = (m.group(4) or '').lower()
    if ampm == 'pm' and h < 12:
        h += 12
    elif ampm == 'am' and h == 12:
        h = 0
    try:
        return time(h, mi, s)
    except ValueError:
        return None


# ------------------------------------------------------------
# Reference IDs, accounts
# ------------------------------------------------------------

_REF_RE = re.compile(
    r'(?:upi\s*ref(?:erence)?|imps\s*ref|ref(?:erence)?|refno|rrn|utr|txn|transaction)'
    r'\s*(?:no|number|id|#)?\.?\s*[:\-#]?\s*([A-Za-z0-9]{6,24})',
    re.IGNORECASE,
)


def find_reference(text: str) -> Optional[str]:
    for m in _REF_RE.finditer(text):
        candidate = m.group(1)
        if sum(c.isdigit() for c in candidate) >= 6:
            return candidate.upper()
    return None


_ACCOUNT_RE = re.compile(
    r'(?:a/c|a/c\.|acct|account|ac)\s*(?:no\.?|number)?\s*[:\-]?\s*'
    r'((?:[x*]+\s*-?\s*)?\d{3,6}\b|\d{9,18}\b)',
    re.IGNORECASE,
)
_CARD_RE = re.compile(
    r'card\s*(?:no\.?)?\s*(?:ending\s*(?:with|in)?)?\s*[:\-]?\s*((?:[x*]+\s*-?\s*)?\d{4})\b'
    r'|(?:card\s+)?ending\s*(?:with|in)?\s*(\d{4})\b',
    re.IGNORECASE,
)


def mask_number(raw: str) -> Optional[str]:
    digits = re.sub(r'\D', '', raw or '')
    if len(digits) < 3:
        return None
    return 'XX' + digits[-4:]


def find_account(text: str) -> Optional[str]:
    """Masked account/card ('XX1234'). Never stores more than the last 4 digits."""
    m = _CARD_RE.search(text)
    if m:
        return mask_number(m.group(1) or m.group(2))
    m = _ACCOUNT_RE.search(text)
    if m:
        return mask_number(m.group(1))
    return None


def mask_long_numbers(text: str) -> str:
    """Replace any 9+ digit run (account/card numbers) with XX + last 4."""
    return re.sub(r'\d{9,}', lambda m: 'XX' + m.group(0)[-4:], text or '')


# ------------------------------------------------------------
# Payment method
# ------------------------------------------------------------

_METHOD_RULES = [
    ('upi', re.compile(r'\bupi\b|\bvpa\b|@(ybl|okaxis|okhdfcbank|oksbi|okicici|paytm|ibl|axl|apl|upi|ptyes|ptsbi|pthdfc|ptaxis)\b', re.I)),
    ('imps', re.compile(r'\bimps\b|\bmmt\b', re.I)),
    ('neft', re.compile(r'\bneft\b', re.I)),
    ('rtgs', re.compile(r'\brtgs\b', re.I)),
    ('atm', re.compile(r'\batm\b|cash\s*withdrawal|\bwdl\b|\bnwd\b', re.I)),
    ('autopay', re.compile(r'\bnach\b|\bach\b|autopay|auto[\s-]?debit|e-?mandate|standing\s+instruction|\bsi\b', re.I)),
    ('card', re.compile(r'\bcard\b|\bpos\b|\becom\b|\bvps\b|\bdebit card\b|\bcredit card\b', re.I)),
    ('wallet', re.compile(r'\bwallet\b', re.I)),
    ('cheque', re.compile(r'\bcheque\b|\bchq\b|\bclg\b|\bclearing\b', re.I)),
    ('netbanking', re.compile(r'net\s*banking|\binb\b|\bib\s+fund|\bonline\s+transfer\b|\bbil/', re.I)),
]


def detect_payment_method(text: str) -> Optional[str]:
    for method, rx in _METHOD_RULES:
        if rx.search(text or ''):
            return method
    return None


# ------------------------------------------------------------
# Bank narrations (statements)
# ------------------------------------------------------------

_VPA_RE = re.compile(r'[a-z0-9.\-_]{2,}@[a-z]{2,}', re.IGNORECASE)
_IFSC_RE = re.compile(r'^[A-Z]{4}0[A-Z0-9]{6}$', re.IGNORECASE)
_NARRATION_NOISE = {
    'upi', 'dr', 'cr', 'p2a', 'p2m', 'payment', 'pay', 'paid', 'sent', 'collect',
    'neft', 'imps', 'rtgs', 'mmt', 'pos', 'ecom', 'ach', 'nach', 'd', 'c',
    'txn', 'transfer', 'trf', 'to', 'from', 'by', 'ref', 'na', 'null', 'upiintent',
    'upi intent', 'ib', 'inb', 'bil', 'onl', 'via',
}


def _is_noise_token(tok: str) -> bool:
    t = tok.strip().lower()
    if not t or t in _NARRATION_NOISE:
        return True
    if _IFSC_RE.match(tok.strip()):
        return True
    if '@' in t:
        return True
    letters = sum(c.isalpha() for c in t)
    digits = sum(c.isdigit() for c in t)
    if letters < 2:
        return True
    if digits > letters:  # refs / masked card numbers like 416021XXXXXX1234
        return True
    return False


def parse_narration(narration: str) -> Dict:
    """
    Pull merchant/counterparty, method, ref, VPA and a P2P/P2M hint out of a
    bank statement narration. Returns keys: merchant_raw, payment_method,
    reference_id, vpa, counterparty_hint ('person' | 'merchant' | None).
    """
    text = (narration or '').strip()
    method = detect_payment_method(text)
    vpa_m = _VPA_RE.search(text)
    vpa = vpa_m.group(0).lower() if vpa_m else None

    reference = find_reference(text)
    if not reference:
        long_digits = re.search(r'(?<!\d)\d{10,22}(?!\d)', text)
        if long_digits and method in ('upi', 'imps', 'neft', 'rtgs'):
            reference = long_digits.group(0)

    hint = None
    upper = text.upper()
    if 'P2A' in upper:
        hint = 'person'
    elif 'P2M' in upper:
        hint = 'merchant'

    merchant_raw = None
    structured = bool(re.match(r'(?i)^\s*(upi|neft|imps|rtgs|mmt|pos|ach|nach|bil|inb|ecom)\b', text)) \
        or text.count('/') >= 2
    if structured:
        for tok in re.split(r'[/|]+|(?<=\w)-(?=\w)|\s-\s', text):
            if not _is_noise_token(tok):
                merchant_raw = tok.strip()
                break
    else:
        merchant_raw = text or None

    if merchant_raw:
        merchant_raw = re.sub(r'\s{2,}', ' ', merchant_raw).strip(' -*/')
        if not merchant_raw:
            merchant_raw = None

    return {
        'merchant_raw': merchant_raw,
        'payment_method': method,
        'reference_id': reference,
        'vpa': vpa,
        'counterparty_hint': hint,
    }


def today() -> date:
    return datetime.now().date()
