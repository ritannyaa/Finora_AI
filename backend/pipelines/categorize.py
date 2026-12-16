"""
Transaction categorization — cheapest reliable source first, AI last.

Tiers (first hit wins):
  1. user override for this merchant          source=user     conf 1.0
  2. individual person -> transfers           source=rule     conf 1.0
  3. bank/system entry (ATM, salary, ...)     source=rule     conf 1.0
  4. known merchant alias default             source=alias    conf 0.95
  5. global merchant cache (earlier AI result) source=cache
  6. keyword rules on merchant + description  source=keyword  conf 0.8
  7. ONE batched AI call for what's left      source=ai
  8. AI unavailable / failed                  category=other, source=pending, conf 0

AI never sees account numbers, reference IDs, balances or person names, and
results for real merchants are cached globally, so each merchant costs at
most one AI call across all users.
"""

import re
from typing import Dict, List, Optional, Tuple, Callable

from backend.pipelines.transaction import CATEGORIES, CATEGORY_LABELS

AI_BATCH_SIZE = 50
CACHE_MIN_CONFIDENCE = 0.7
# Below this identity confidence a merchant is never written to the shared
# cache, and neither is any identity that was guessed (fuzzy / ambiguous /
# description-only) — one user's shaky match must not label everyone's rows.
CACHE_MIN_MERCHANT_CONFIDENCE = 0.5

_KEYWORD_RULES: List[Tuple[re.Pattern, str]] = [
    (re.compile(r'\b(electricity|power\s+bill|bescom|water\s+bill|gas\s+bill|recharge|prepaid|postpaid|'
                r'broadband|fibernet|dth|insurance|premium|lic\b|municipal|property\s+tax|maintenance)\b', re.I), 'bills'),
    (re.compile(r'\b(petrol|diesel|fuel|filling\s+station|hpcl|iocl|bpcl|fastag|toll|parking|metro|cab|taxi|'
                r'auto\s*rickshaw)\b', re.I), 'transport'),
    (re.compile(r'\b(pharma|pharmacy|medical|medicals|chemist|hospital|clinic|diagnostic|diagnostics|'
                r'dental|doctor|labs?|gym|fitness|yoga)\b', re.I), 'health'),
    # "hotel" is deliberately NOT here: in India it usually names a restaurant
    # ("Hotel Saravana Bhavan"); stays are covered by aliases (OYO, MakeMyTrip...).
    (re.compile(r'\b(airline|airlines|airways|flight|resort|irctc|railway|travels|tours|holiday)\b', re.I), 'travel'),
    (re.compile(r'\b(school|college|university|tuition|coaching|academy|institute|fees|course)\b', re.I), 'education'),
    (re.compile(r'\b(supermarket|hypermarket|kirana|grocery|groceries|provision|vegetables?|fruits?|dairy|milk)\b', re.I), 'groceries'),
    (re.compile(r'\b(restaurant|cafe|caf[eé]|coffee|bakery|bakers|sweets|dhaba|biryani|pizza|burger|'
                r'kitchen|canteen|mess|food|foods|eatery|brewpub|bar|hotel|bhavan|bhawan|tiffin|darshini)\b', re.I), 'food'),
    (re.compile(r'\b(cinema|cinemas|movies?|multiplex|gaming|games)\b', re.I), 'entertainment'),
    (re.compile(r'\b(fashion|apparel|garments|textiles|footwear|electronics|mobiles|jewell?ers|'
                r'opticals|furniture|books?|bookstore|store|stores|mart)\b', re.I), 'shopping'),
    (re.compile(r'\b(rent|landlord|emi|loan)\b', re.I), 'bills'),
]
_CREDIT_KEYWORDS = re.compile(r'\b(cashback|interest|salary|dividend|payout|stipend)\b', re.I)


# ------------------------------------------------------------
# Data access — kept as module functions so tests can replace them.
# ------------------------------------------------------------

def _db():
    from db_client import supabase  # lazy: importing this module needs no DB
    return supabase


def load_overrides(user_id: str, keys: List[str]) -> Dict[str, str]:
    """{merchant_key: category} for this user's manual category corrections."""
    return {k: v['category'] for k, v in load_user_merchant_overrides(user_id, keys).items() if v.get('category')}


def load_user_merchant_overrides(user_id: str, keys: List[str]) -> Dict[str, Dict]:
    """{merchant_key: {"category", "display_name"}} — either may be None."""
    if not keys:
        return {}
    try:
        try:
            rows = (
                _db().table('user_category_overrides')
                .select('merchant_key, category, display_name')
                .eq('user_id', user_id)
                .in_('merchant_key', keys)
                .execute().data or []
            )
        except Exception:
            # Migration 002 not applied yet: no display_name column
            rows = (
                _db().table('user_category_overrides')
                .select('merchant_key, category')
                .eq('user_id', user_id)
                .in_('merchant_key', keys)
                .execute().data or []
            )
        return {
            r['merchant_key']: {'category': r.get('category'), 'display_name': r.get('display_name')}
            for r in rows
        }
    except Exception as e:
        print(f"Override lookup failed: {e}")
        return {}


def load_cache(keys: List[str]) -> Dict[str, Tuple[str, float]]:
    if not keys:
        return {}
    try:
        rows = (
            _db().table('merchant_category_cache')
            .select('merchant_key, category, confidence')
            .in_('merchant_key', keys)
            .execute().data or []
        )
        return {r['merchant_key']: (r['category'], float(r['confidence'] or 0)) for r in rows}
    except Exception as e:
        print(f"Category cache lookup failed: {e}")
        return {}


def save_cache(entries: List[Dict]) -> None:
    if not entries:
        return
    try:
        _db().table('merchant_category_cache').upsert(entries, on_conflict='merchant_key').execute()
    except Exception as e:
        print(f"Category cache write failed: {e}")


def save_override(user_id: str, merchant_key: str, category: Optional[str] = None,
                  display_name: Optional[str] = None) -> None:
    """Remember a user's correction. Only the fields given are changed."""
    from datetime import datetime, timezone
    row = {'user_id': user_id, 'merchant_key': merchant_key,
           'updated_at': datetime.now(timezone.utc).isoformat()}
    if category is not None:
        row['category'] = category
    if display_name is not None:
        row['display_name'] = display_name
    _db().table('user_category_overrides').upsert(row, on_conflict='user_id,merchant_key').execute()


def apply_display_overrides(txns: List, user_id: str) -> None:
    """Use the name a user gave a merchant (Review inbox → rename) for new rows too."""
    keys = sorted({t.merchant_key for t in txns if t.merchant_key})
    names = {k: v['display_name'] for k, v in load_user_merchant_overrides(user_id, keys).items()
             if v.get('display_name')}
    for t in txns:
        if t.merchant_key in names:
            t.merchant = names[t.merchant_key]


def cacheable_identity(txn) -> bool:
    """Is this merchant identity solid enough to share its category with every user?"""
    from backend.pipelines.merchants import GUESSED_METHODS
    if txn.counterparty_type != 'merchant' or not txn.merchant_key:
        return False
    method = getattr(txn, 'merchant_match_method', None)
    if method in GUESSED_METHODS:
        return False
    conf = getattr(txn, 'merchant_confidence', None)
    # Rows built outside the normalizer (conf never set) keep the old behaviour.
    return method is None or (conf or 0) >= CACHE_MIN_MERCHANT_CONFIDENCE


# ------------------------------------------------------------
# AI
# ------------------------------------------------------------

def _amount_bucket(amount: float) -> str:
    if amount < 500:
        return 'under 500'
    if amount < 2000:
        return '500-2000'
    if amount < 10000:
        return '2000-10000'
    return 'over 10000'


def sanitize_for_ai(text: str) -> str:
    """Drop digits, VPAs/emails, account markers — keep only descriptive words."""
    t = re.sub(r'\S+@\S+', ' ', text or '')
    t = re.sub(r'(?i)\b(a/c|acct|account|card|xx+\w*|ref\w*|rrn|utr|avl|bal|balance|limit)\b', ' ', t)
    t = re.sub(r'[\d₹]+', ' ', t)
    t = re.sub(r'(?i)\b(rs|inr)\b\.?', ' ', t)
    t = re.sub(r'[^\w&\'\- ]+', ' ', t)
    return re.sub(r'\s+', ' ', t).strip()[:100]


def ai_categorize(items: List[Dict], user_id: str) -> Optional[Dict[int, Tuple[str, float]]]:
    """
    items: [{"id", "merchant", "context", "method", "direction", "amount_range"}]
    Returns {id: (category, confidence)} or None if AI is unavailable.
    """
    try:
        from backend.services.ai_service import ai_assistant
    except Exception as e:
        print(f"AI unavailable for categorization: {e}")
        return None

    if not ai_assistant._check_quota(user_id):
        return None

    allowed = ', '.join(f'"{k}" ({CATEGORY_LABELS[k]})' for k in CATEGORIES)
    system_prompt = (
        'You categorize Indian bank transactions. For each item choose exactly one '
        f'category key from: {allowed}. '
        'Use "transfers" for money moved between people or own accounts, "income" only for '
        'money received as salary/interest/cashback. If unsure, use "other" with low confidence. '
        'Return ONLY JSON: {"results": [{"id": 0, "category": "food", "confidence": 0.9}]} '
        'with confidence between 0 and 1. Do not invent merchants or add items.'
    )
    import json as _json
    user_prompt = 'Transactions:\n' + _json.dumps(items, ensure_ascii=False) + '\nReturn JSON only.'

    result = ai_assistant._call_groq(
        system_prompt, user_prompt,
        model=ai_assistant.FAST_MODEL,
        max_tokens=60 + 30 * len(items),
        temperature=0,
    )
    if not result.get('success'):
        print(f"AI categorization failed: {result.get('error')}")
        return None
    try:
        parsed = ai_assistant._parse_llm_json(result['content'])
    except Exception:
        print('AI categorization returned unreadable JSON')
        return None
    ai_assistant._update_quota(user_id, result.get('tokens', 0))

    valid_ids = {it['id'] for it in items}
    out: Dict[int, Tuple[str, float]] = {}
    for r in parsed.get('results', []) if isinstance(parsed, dict) else []:
        try:
            rid = int(r.get('id'))
            conf = float(r.get('confidence', 0))
        except (TypeError, ValueError):
            continue
        if rid not in valid_ids:
            continue
        cat = str(r.get('category', '')).strip().lower()
        if cat not in CATEGORIES:
            cat, conf = 'other', 0.0
        out[rid] = (cat, max(0.0, min(1.0, conf)))
    return out


# ------------------------------------------------------------
# Main entry point
# ------------------------------------------------------------

def _keyword_category(txn) -> Optional[str]:
    text = f'{txn.merchant or ""} {txn.merchant_raw or ""} {txn.description or ""}'
    if txn.direction == 'credit' and _CREDIT_KEYWORDS.search(text):
        return 'income'
    probe = f'{txn.merchant or ""} {txn.merchant_raw or ""}'
    for rx, category in _KEYWORD_RULES:
        if rx.search(probe):
            return category
    return None


def _set(txn, category: str, confidence: float, source: str) -> None:
    txn.category = category if category in CATEGORIES else 'other'
    conf = confidence if category in CATEGORIES else 0.0
    # A category looked up *by merchant* can't be more certain than the
    # merchant identity it was looked up with.
    if source in ('alias', 'cache') and getattr(txn, 'merchant_match_method', None):
        conf = min(conf, float(getattr(txn, 'merchant_confidence', 0) or 0))
    txn.category_confidence = round(conf, 2)
    txn.category_source = source


def categorize_batch(
    txns: List,
    user_id: str,
    ai_fn: Optional[Callable] = None,
) -> Dict[str, int]:
    """Fill category fields on normalized ParsedTransactions in place. Returns tier stats."""
    ai_fn = ai_fn or ai_categorize
    stats = {s: 0 for s in ('user', 'rule', 'alias', 'cache', 'keyword', 'ai', 'pending')}

    keys = sorted({t.merchant_key for t in txns if t.merchant_key})
    overrides = load_overrides(user_id, keys)
    cache = load_cache([t.merchant_key for t in txns if cacheable_identity(t)])

    remaining = []
    for t in txns:
        if t.merchant_key and t.merchant_key in overrides:
            _set(t, overrides[t.merchant_key], 1.0, 'user')
        elif t.counterparty_type == 'person':
            _set(t, 'transfers', 1.0, 'rule')
        elif t.counterparty_type == 'bank' and t.default_category:
            _set(t, t.default_category, 1.0, 'rule')
        elif t.default_category:
            _set(t, t.default_category, 0.95, 'alias')
        elif t.merchant_key and t.merchant_key in cache and cacheable_identity(t):
            cat, conf = cache[t.merchant_key]
            _set(t, cat, conf, 'cache')
        elif _keyword_category(t):
            _set(t, _keyword_category(t), 0.8, 'keyword')
        else:
            remaining.append(t)
            continue
        stats[t.category_source] += 1

    if remaining:
        # One AI item per unique merchant (or per unique text when unknown)
        groups: Dict[str, List] = {}
        for t in remaining:
            groups.setdefault(t.merchant_key or t.display_name.lower(), []).append(t)

        items, id_to_group = [], {}
        for i, (gkey, group) in enumerate(groups.items()):
            t = group[0]
            known_name = t.counterparty_type in ('merchant', 'gateway') and t.merchant
            context = '' if known_name else sanitize_for_ai(t.description)
            # Never fall back to display_name here: for an unnamed payee it is
            # the raw SMS/narration, which carries account and reference numbers.
            name = t.merchant if known_name else sanitize_for_ai(t.merchant or t.merchant_raw or '')
            items.append({
                'id': i,
                'merchant': name or 'unknown',
                'context': context,
                'method': t.payment_method or 'unknown',
                'direction': t.direction,
                'amount_range': _amount_bucket(t.amount),
            })
            id_to_group[i] = gkey

        results: Dict[int, Tuple[str, float]] = {}
        for start in range(0, len(items), AI_BATCH_SIZE):
            chunk = items[start:start + AI_BATCH_SIZE]
            got = ai_fn(chunk, user_id)
            if got is None:
                break  # AI down / quota — remaining rows stay pending
            results.update(got)

        cache_entries = []
        for i, gkey in id_to_group.items():
            group = groups[gkey]
            if i in results:
                cat, conf = results[i]
                if cat not in CATEGORIES:
                    cat, conf = 'other', 0.0
                conf = max(0.0, min(1.0, float(conf)))
                for t in group:
                    _set(t, cat, conf, 'ai')
                    stats['ai'] += 1
                lead = group[0]
                if cacheable_identity(lead) and conf >= CACHE_MIN_CONFIDENCE:
                    cache_entries.append({
                        'merchant_key': lead.merchant_key, 'category': cat,
                        'confidence': conf, 'model': 'groq',
                    })
            else:
                for t in group:
                    _set(t, 'other', 0.0, 'pending')
                    stats['pending'] += 1
        save_cache(cache_entries)

    return stats
