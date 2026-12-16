"""
AI extraction fallback — used ONLY when the rule-based extractors return
nothing for non-empty input (an unknown statement layout, an unusual SMS).

Every AI row is checked against the source text before it is accepted:
  * the amount must literally appear in the source (any format: 1,299.00 / 1299)
  * the date must appear in the source (SMS with no date -> received time)
  * the merchant must be a substring of the source, otherwise it is dropped
  * direction must be debit/credit
Rows are marked extraction_method='ai', confidence capped at 0.6.
"""

import re
from datetime import datetime
from typing import List, Optional, Tuple, Callable

from backend.pipelines.transaction import ParsedTransaction, DIRECTIONS, PAYMENT_METHODS
from backend.pipelines import extract_common as ec

MAX_AI_CHARS = 12000
AI_CONFIDENCE_CAP = 0.6

_SYSTEM_PROMPT = (
    'You extract bank transactions from text. Copy values exactly as they appear; '
    'never guess. Return ONLY a JSON object: '
    '{"transactions": [{"date": "YYYY-MM-DD or null", "merchant": "payee/payer text as written or null", '
    '"amount": 123.45, "direction": "debit|credit", "reference_id": "string or null", '
    '"payment_method": "upi|card|neft|imps|rtgs|atm|netbanking|wallet|autopay|cheque|null"}]}. '
    'debit = money out of the account holder, credit = money in. Skip balances, limits, totals, '
    'dues, OTPs, failed or declined transactions. If nothing qualifies return {"transactions": []}.'
)


def call_ai(text: str, user_id: str, max_tokens: int) -> Tuple[Optional[dict], Optional[str], int]:
    """(parsed JSON, error, tokens). Isolated so tests can replace it."""
    try:
        from backend.services.ai_service import ai_assistant
    except Exception as e:
        return None, f'AI unavailable: {e}', 0
    if not ai_assistant._check_quota(user_id):
        return None, 'Daily AI quota exceeded. Try again tomorrow.', 0
    result = ai_assistant._call_groq(
        _SYSTEM_PROMPT, f'Text:\n\n{text}\n\nReturn JSON only.',
        model=ai_assistant.SMART_MODEL, max_tokens=max_tokens, temperature=0,
    )
    if not result.get('success'):
        return None, result.get('error', 'AI extraction failed'), 0
    try:
        parsed = ai_assistant._parse_llm_json(result['content'])
    except Exception:
        return None, 'AI returned an unreadable response', 0
    ai_assistant._update_quota(user_id, result.get('tokens', 0))
    return parsed, None, result.get('tokens', 0)


def _source_line_with(text: str, amount: float) -> str:
    for line in text.splitlines():
        if amount in ec.find_all_amounts(line):
            return re.sub(r'\s+', ' ', line).strip()[:300]
    return ''


def ai_extract(
    text: str,
    source: str,
    user_id: str,
    received_at: Optional[datetime] = None,
    ai_fn: Optional[Callable] = None,
) -> Tuple[List[ParsedTransaction], Optional[str], int]:
    """Returns (validated transactions, error, rows rejected by validation)."""
    ai_fn = ai_fn or call_ai
    text = (text or '')[:MAX_AI_CHARS]
    if not text.strip():
        return [], 'Nothing to read', 0

    max_tokens = 300 if source == 'sms' else 3000
    parsed, error, _ = ai_fn(text, user_id, max_tokens)
    if error:
        return [], error, 0

    source_amounts = ec.find_all_amounts(text)
    source_dates = ec.find_all_dates(text)
    text_lower = re.sub(r'\s+', ' ', text.lower())

    accepted: List[ParsedTransaction] = []
    rejected = 0
    rows = parsed.get('transactions', []) if isinstance(parsed, dict) else []
    for row in rows if isinstance(rows, list) else []:
        if not isinstance(row, dict):
            rejected += 1
            continue
        try:
            amount = round(abs(float(row.get('amount'))), 2)
        except (TypeError, ValueError):
            rejected += 1
            continue
        direction = str(row.get('direction') or '').lower()
        if amount <= 0 or amount not in source_amounts or direction not in DIRECTIONS:
            rejected += 1
            continue

        txn_date, date_source = None, 'text'
        ai_date = ec.parse_date_str(str(row.get('date') or ''))
        if ai_date and ai_date in source_dates:
            txn_date = ai_date
        elif source == 'sms' and not source_dates and received_at:
            txn_date, date_source = received_at.date(), 'received'
        if not txn_date:
            rejected += 1
            continue

        merchant = str(row.get('merchant') or '').strip() or None
        if merchant and re.sub(r'\s+', ' ', merchant.lower()) not in text_lower:
            merchant = None  # not in the source -> not trusted

        ref = str(row.get('reference_id') or '').strip() or None
        if ref and ref.lower() not in text_lower:
            ref = None
        method = str(row.get('payment_method') or '').lower() or None
        if method not in PAYMENT_METHODS:
            method = None

        description = text.strip()[:300] if source == 'sms' else (_source_line_with(text, amount) or merchant or '')
        accepted.append(ParsedTransaction(
            amount=amount,
            transaction_date=txn_date,
            direction=direction,
            source=source,
            description=description,
            merchant_raw=merchant,
            currency='INR' if re.search(r'₹|\binr\b|\brs\b', text_lower) else None,
            payment_method=method or ec.detect_payment_method(description),
            reference_id=ref.upper() if ref else None,
            account_masked=ec.find_account(text) if source == 'sms' else None,
            extraction_method='ai',
            extraction_confidence=AI_CONFIDENCE_CAP if merchant else 0.4,
            date_source=date_source,
        ))
    return accepted, None, rejected
