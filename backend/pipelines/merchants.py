"""
Merchant normalization: map the many spellings banks use for the same
business ("AMAZON PAY", "AMZN MKTP", "amazon.in") to one canonical merchant,
and tell real merchants apart from payment gateways, individual people and
bank/system entries.

Data lives in merchant_aliases.json so new merchants can be added without
touching code. Pure functions, no I/O beyond loading that file once.
"""

import json
import os
import re
from dataclasses import dataclass
from typing import Optional, List, Dict, Tuple

from rapidfuzz import fuzz, process

_ALIAS_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'merchant_aliases.json')

# Bank/system-generated entries — fixed labels, never sent to AI.
# (regex, key, display name, default category). Matched against merchant
# text + full description, except keys in _RAW_ONLY_RULES (merchant text only,
# so an SMS footer mentioning "charges" doesn't hijack a real transaction).
_BANK_RULES: List[Tuple[re.Pattern, str, str, str]] = [
    (re.compile(r'\batm\b|cash\s*withdrawal|\bwdl\b|\bnwd\b|\bcash\s*wd', re.I), 'atm_withdrawal', 'ATM Withdrawal', 'other'),
    (re.compile(r'payment\s+received|thank\s+you\s+for\s+(your\s+)?payment|credit\s*card\s*(bill\s*)?payment|\bcc\s*payment|card\s*bill\s*pay', re.I), 'card_payment', 'Credit Card Payment', 'transfers'),
    (re.compile(r'\binterest\b|\bint\.?\s*(pd|paid|cr)\b|\bsb\s*int', re.I), 'interest', 'Interest', 'income'),
    (re.compile(r'\bsalary\b|\bsal\s+for\b|\bpayroll\b', re.I), 'salary', 'Salary', 'income'),
    (re.compile(r'\bdividend\b', re.I), 'dividend', 'Dividend', 'income'),
    (re.compile(r'\bcashback\b', re.I), 'cashback', 'Cashback', 'income'),
    (re.compile(r'\b(charges?|fee|penalty|amc|sms\s*alert|gst\s+on)\b', re.I), 'bank_charges', 'Bank Charges', 'bills'),
]
_RAW_ONLY_RULES = {'bank_charges', 'cashback'}

# Words that only appear in business names — evidence an unknown payee is a merchant.
_BUSINESS_WORDS = {
    'ltd', 'limited', 'pvt', 'private', 'llp', 'inc', 'corp', 'co', 'company',
    'store', 'stores', 'mart', 'shop', 'shoppe', 'traders', 'trading', 'enterprises',
    'enterprise', 'services', 'service', 'solutions', 'technologies', 'tech',
    'foods', 'food', 'cafe', 'restaurant', 'hotel', 'hotels', 'bakery', 'bakers',
    'sweets', 'medical', 'medicals', 'pharma', 'pharmacy', 'chemist', 'chemists',
    'hospital', 'clinic', 'diagnostics', 'labs', 'school', 'academy', 'college',
    'institute', 'motors', 'automobiles', 'fuel', 'petroleum', 'filling', 'station',
    'agency', 'agencies', 'centre', 'center', 'kirana', 'supermarket', 'hypermarket',
    'retail', 'fashion', 'textiles', 'garments', 'electronics', 'mobiles', 'salon',
    'spa', 'gym', 'fitness', 'travels', 'tours', 'bar', 'kitchen', 'dhaba', 'bhavan',
    'mess', 'canteen', 'general', 'industries', 'international', 'online', 'digital',
    'ventures', 'associates', 'distributors', 'hardware', 'opticals', 'jewellers',
    'enterprise', 'payments', 'bill', 'recharge', 'utility', 'electricity', 'water',
    'gas', 'broadband', 'insurance', 'finance', 'loans', 'emi',
}

# Tokens that carry no identity — stripped before matching / key derivation.
_NOISE_TOKENS = {
    'pvt', 'ltd', 'private', 'limited', 'india', 'in', 'com', 'www', 'co',
    'pos', 'ecom', 'order', 'orders', 'payment', 'payments', 'txn', 'purchase',
    'the', 'upi', 'imps', 'neft', 'rtgs', 'ach', 'nach', 'dr', 'cr', 'ref',
    'p2m', 'p2a', 'via', 'to', 'at', 'for', 'from', 'by', 'on', 'trf', 'transfer',
    'bangalore', 'bengaluru', 'blr', 'mumbai', 'bombay', 'delhi', 'new', 'chennai',
    'hyderabad', 'hyd', 'pune', 'kolkata', 'gurgaon', 'gurugram', 'noida',
    'ahmedabad', 'jaipur', 'kochi', 'mg', 'road', 'ind', 'inr', 'rs', 'ka', 'mh', 'tn',
}

_PERSON_HANDLE_RE = re.compile(r'^\+?\d{10,12}$')


@dataclass
class Alias:
    key: str
    name: str
    type: str
    category: Optional[str]
    patterns: List[str]


def clean_text(text: str) -> str:
    """Lowercase, punctuation -> space, collapse whitespace."""
    t = (text or '').lower()
    t = re.sub(r'[^a-z0-9]+', ' ', t)
    return re.sub(r'\s+', ' ', t).strip()


def _strip_noise(cleaned: str) -> str:
    tokens = [
        tok for tok in cleaned.split()
        if tok not in _NOISE_TOKENS and not tok.isdigit()
        and not (sum(c.isdigit() for c in tok) >= 4)  # refs, masked cards
    ]
    return ' '.join(tokens)


def _load_aliases() -> List[Alias]:
    with open(_ALIAS_PATH, encoding='utf-8') as f:
        raw = json.load(f)
    return [
        Alias(
            key=a['key'], name=a['name'], type=a['type'], category=a.get('category'),
            patterns=[clean_text(p) for p in a['patterns'] if clean_text(p)],
        )
        for a in raw
    ]


ALIASES: List[Alias] = _load_aliases()
_BY_KEY: Dict[str, Alias] = {a.key: a for a in ALIASES}

# (compiled word-boundary regex, alias), longest pattern first so that
# "swiggy instamart" wins over "swiggy" and "amazon prime" over "amazon".
_PATTERNS: List[Tuple[re.Pattern, Alias]] = sorted(
    (
        (re.compile(r'(?<![a-z0-9])' + re.escape(p) + r'(?![a-z0-9])'), a)
        for a in ALIASES for p in a.patterns
    ),
    key=lambda pa: -len(pa[0].pattern),
)

# Single-word patterns (>= 5 chars) eligible for typo-tolerant matching.
_FUZZY_CHOICES: Dict[str, Alias] = {
    p: a for a in ALIASES for p in a.patterns if ' ' not in p and len(p) >= 5
}


def get_alias(key: str) -> Optional[Alias]:
    return _BY_KEY.get(key)


def _match_aliases(cleaned: str) -> List[Alias]:
    """All aliases whose pattern appears in the text, longest match first."""
    hits: List[Alias] = []
    for rx, alias in _PATTERNS:
        if rx.search(cleaned) and alias not in hits:
            hits.append(alias)
    return hits


FUZZY_CUTOFF = 90
FUZZY_AMBIGUITY_MARGIN = 3  # a different merchant this close to the best score -> don't guess


def _fuzzy_match(cleaned: str) -> Optional[Alias]:
    """
    Typo tolerance per token (e.g. 'swigy' -> swiggy). Strict cutoff on purpose,
    and refuses to pick when a *different* merchant scores almost as well —
    a wrong identity is worse than an unknown one.
    """
    for tok in cleaned.split():
        if len(tok) < 5:
            continue
        hits = process.extract(tok, _FUZZY_CHOICES.keys(), scorer=fuzz.ratio,
                               score_cutoff=FUZZY_CUTOFF, limit=5)
        if not hits:
            continue
        best = _FUZZY_CHOICES[hits[0][0]]
        rivals = [h for h in hits[1:]
                  if _FUZZY_CHOICES[h[0]].key != best.key and hits[0][1] - h[1] <= FUZZY_AMBIGUITY_MARGIN]
        if rivals:
            continue
        return best
    return None


def _looks_like_person(raw: str) -> bool:
    """2–3 alphabetic words, no business vocabulary: 'RAMESH KUMAR', 'Priya S'."""
    words = clean_text(raw).split()
    if not 1 <= len(words) <= 4:
        return False
    if any(w in _BUSINESS_WORDS for w in words):
        return False
    if not all(w.isalpha() for w in words):
        return False
    return len(words) >= 2 or (len(words) == 1 and len(words[0]) >= 3)


_TRAILING_NOISE_RE = re.compile(r'(\s+(payment|payments|order|purchase|txn|transaction|pos))+$', re.I)


def _title(raw: str) -> str:
    cleaned = re.sub(r'\s+', ' ', re.sub(r'[*_#|]+', ' ', raw or '')).strip(' -./')
    cleaned = re.sub(r'\b\d{4,}\b', '', cleaned).strip()
    cleaned = _TRAILING_NOISE_RE.sub('', cleaned).strip() or cleaned
    return ' '.join(w.capitalize() if w.isupper() or w.islower() else w for w in cleaned.split())[:60]


def _slug(text: str) -> str:
    return re.sub(r'\s+', '_', text.strip())[:48]


# How sure we are about the counterparty's identity, per resolution path.
# Used to gate category caching and to flag rows for review.
MATCH_CONFIDENCE = {
    'bank_rule': 0.98,
    'alias': 0.95,
    'alias_vpa': 0.9,
    'alias_description': 0.75,
    'ambiguous': 0.45,
    'fuzzy': 0.7,
    'person_strong': 0.85,   # P2A hint or phone-number VPA
    'person_shape': 0.6,     # only looks like a personal name
    'gateway': 0.4,
    'text_business': 0.5,    # unknown payee, but its own text says it is a business
    'text': 0.3,
    'none': 0.0,
}

# Identities that were inferred rather than read — never shared via the global cache.
GUESSED_METHODS = {'ambiguous', 'fuzzy', 'alias_description'}


@dataclass
class NormalizedMerchant:
    merchant: Optional[str]
    merchant_key: Optional[str]
    counterparty_type: str
    default_category: Optional[str]
    match_method: str = 'none'
    confidence: float = 0.0


def normalize(
    merchant_raw: Optional[str],
    description: str = '',
    vpa: Optional[str] = None,
    counterparty_hint: Optional[str] = None,
    payment_method: Optional[str] = None,
) -> NormalizedMerchant:
    """
    Resolve a counterparty. Order:
      1. bank/system entries (ATM, interest, card bill, salary, charges)
      2. alias match on merchant text, then VPA handle, then full description
         (gateways are skipped when a real merchant also appears: RAZORPAY*SWIGGY -> Swiggy)
      3. typo-tolerant match on single tokens
      4. person detection (UPI P2A, phone-number VPA, personal-name shape)
      5. unknown payee: keep the source text as the name — never invented
    """
    description = description or ''
    raw = (merchant_raw or '').strip()

    # 1. Bank / system entries
    probe = f'{raw} {description}'
    for rx, key, name, category in _BANK_RULES:
        if rx.search(raw if key in _RAW_ONLY_RULES else probe):
            # Don't let "fee"/"charges" swallow a real merchant like "School Fees Pvt"
            if key == 'bank_charges' and raw and _match_aliases(clean_text(raw)):
                break
            return NormalizedMerchant(name, key, 'bank', category,
                                      'bank_rule', MATCH_CONFIDENCE['bank_rule'])

    vpa_handle = (vpa or '').split('@')[0].lower() if vpa else ''

    # 2. Alias match: merchant text first (most specific), then VPA, then description
    gateway_hit: Optional[Alias] = None
    methods = ('alias', 'alias_vpa', 'alias_description')
    for i, candidate in enumerate((raw, re.sub(r'[\d.\-_]+', ' ', vpa_handle), description)):
        cleaned = _strip_noise(clean_text(candidate))
        if not cleaned:
            continue
        hits = _match_aliases(cleaned)
        real = [h for h in hits if h.type != 'gateway']
        if real:
            a = real[0]
            method = methods[i]
            # Two different real merchants named in free text: we picked one,
            # but say so — the row goes to review instead of being trusted.
            if i == 2 and len({h.key for h in real}) > 1 and not any(
                    a.key != h.key and (a.key in h.key or h.key in a.key) for h in real):
                method = 'ambiguous'
            return NormalizedMerchant(a.name, a.key, 'merchant', a.category,
                                      method, MATCH_CONFIDENCE[method])
        # A wallet named elsewhere in the description ("...using PhonePe")
        # is just the app used, not the payee — only count it when the
        # payee text itself is a gateway or there is no payee text at all.
        if hits and not gateway_hit and (i < 2 or not raw):
            gateway_hit = hits[0]

    # 3. Typo-tolerant
    for candidate in (raw, description):
        cleaned = _strip_noise(clean_text(candidate))
        fuzzy = _fuzzy_match(cleaned) if cleaned else None
        if fuzzy and fuzzy.type != 'gateway':
            return NormalizedMerchant(fuzzy.name, fuzzy.key, 'merchant', fuzzy.category,
                                      'fuzzy', MATCH_CONFIDENCE['fuzzy'])

    # 4. Individuals
    strong_person = counterparty_hint == 'person' or bool(_PERSON_HANDLE_RE.match(vpa_handle))
    is_person = (
        strong_person
        or (
            payment_method in ('upi', 'imps', 'neft', 'rtgs')
            and counterparty_hint != 'merchant'
            and bool(raw) and _looks_like_person(raw)
        )
    )
    if is_person and not gateway_hit:
        name = _title(raw) if raw and '@' not in raw and not any(c.isdigit() for c in raw) else None
        if not name and vpa_handle and re.fullmatch(r'[a-z]+([._][a-z]+){0,2}', vpa_handle):
            name = _title(re.sub(r'[._]', ' ', vpa_handle))  # priya.sharma@okaxis -> Priya Sharma
        # Key is only ever used for this user's own overrides; never cached globally.
        key = 'person:' + _slug(clean_text(name or vpa_handle or raw)) if (name or vpa_handle or raw) else None
        conf_key = 'person_strong' if strong_person else 'person_shape'
        return NormalizedMerchant(name or 'UPI Transfer', key, 'person', 'transfers',
                                  'person', MATCH_CONFIDENCE[conf_key])

    if gateway_hit:
        # Only a gateway/wallet is visible (e.g. "PAYTM", "RAZORPAY PAYMENTS")
        return NormalizedMerchant(gateway_hit.name, gateway_hit.key, 'gateway', None,
                                  'gateway', MATCH_CONFIDENCE['gateway'])

    # 5. Unknown payee — derived from the source text, not made up
    cleaned_raw = _strip_noise(clean_text(raw))
    if not cleaned_raw:
        return NormalizedMerchant(None, None, 'unknown', None, 'none', MATCH_CONFIDENCE['none'])

    words = set(clean_text(raw).split())
    has_business_evidence = (
        bool(words & _BUSINESS_WORDS)
        or counterparty_hint == 'merchant'
        or payment_method == 'card'
    )
    return NormalizedMerchant(
        _title(raw),
        _slug(cleaned_raw),
        'merchant' if has_business_evidence else 'unknown',
        None,
        'text',
        MATCH_CONFIDENCE['text_business' if has_business_evidence else 'text'],
    )


def apply(txn) -> None:
    """Fill the normalization fields of a ParsedTransaction in place."""
    n = normalize(txn.merchant_raw, txn.description, txn.vpa, txn.counterparty_hint, txn.payment_method)
    txn.merchant = n.merchant
    txn.merchant_key = n.merchant_key
    txn.counterparty_type = n.counterparty_type
    txn.default_category = n.default_category
    txn.merchant_match_method = n.match_method
    txn.merchant_confidence = n.confidence
