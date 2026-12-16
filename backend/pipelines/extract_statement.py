"""
Rule-based extraction from CSV and PDF bank / credit-card statements.

One tabular parser serves CSV files and PDF tables (pdfplumber). PDFs whose
text has no detectable table fall back to a line parser
("<date> <description> <amount> [<balance>]").

Debit vs credit, in order of reliability:
  separate debit/credit columns -> Dr/Cr column -> "Cr"/"Dr" suffix on the
  amount -> running-balance delta -> sign convention (card vs bank statement)
  -> all-positive "spend list" (treated as debits, lower confidence).
"""

import csv
import io
import re
from dataclasses import dataclass, field
from typing import Dict, List, Optional

from backend.pipelines.transaction import ParsedTransaction
from backend.pipelines import extract_common as ec

HEADER_ALIASES: Dict[str, List[str]] = {
    'date': ['date', 'transaction date', 'txn date', 'tran date', 'trans date', 'txn dt',
             'value date', 'value dt', 'posting date', 'post date'],
    'desc': ['description', 'narration', 'particulars', 'transaction details', 'details',
             'transaction remarks', 'remarks', 'transaction description', 'merchant', 'merchant name'],
    'debit': ['debit', 'withdrawal', 'withdrawals', 'withdrawal amt', 'withdrawal amount',
              'debit amount', 'debit amt', 'dr amount', 'dr'],
    'credit': ['credit', 'deposit', 'deposits', 'deposit amt', 'deposit amount',
               'credit amount', 'credit amt', 'cr amount', 'cr'],
    'amount': ['amount', 'transaction amount', 'txn amount', 'amt'],
    'drcr': ['dr cr', 'cr dr', 'debit credit', 'transaction type', 'txn type', 'type'],
    'ref': ['chq ref no', 'chq no', 'cheque no', 'ref no', 'reference no', 'reference number',
            'ref', 'reference', 'utr no', 'utr', 'transaction id', 'txn id'],
    'balance': ['balance', 'closing balance', 'running balance', 'available balance', 'bal'],
}

_SKIP_LINE_RE = re.compile(
    r'\b(total|opening\s+balance|closing\s+balance|brought\s+forward|carried\s+forward|b/f|c/f|'
    r'statement\s+(period|date|summary)|page\s+\d|minimum\s+(amount\s+)?due|credit\s+limit|payment\s+due)\b',
    re.IGNORECASE,
)
_CARD_STATEMENT_RE = re.compile(r'credit\s*card|card\s*statement|card\s*holder|cardholder', re.IGNORECASE)
_TRAILING_AMOUNTS_RE = re.compile(
    r'((?:\s+-?(?:₹|rs\.?|inr)?\s*-?\(?\d{1,3}(?:,\d{2,3})*(?:\.\d{2})\)?(?:\s*(?:cr|dr)\b\.?)?){1,3})\s*$',
    re.IGNORECASE,
)


@dataclass
class StatementResult:
    txns: List[ParsedTransaction] = field(default_factory=list)
    rows_seen: int = 0
    skipped: int = 0
    unparsed_samples: List[str] = field(default_factory=list)
    raw_text: str = ''            # for the AI fallback, only used if txns is empty
    is_card_statement: bool = False


def _norm_header(h: str) -> str:
    return re.sub(r'\s+', ' ', re.sub(r'[^a-z0-9]+', ' ', (h or '').lower())).strip()


def _map_header(cells: List[str]) -> Optional[Dict[str, int]]:
    """Column index per field, or None if this row isn't a header."""
    headers = [_norm_header(c) for c in cells]
    # strip currency suffixes: "amount inr", "withdrawal amt rs"
    headers = [re.sub(r'\s+(inr|rs|in rs)$', '', h) for h in headers]
    mapping: Dict[str, int] = {}
    for fld, aliases in HEADER_ALIASES.items():
        best = None  # (alias rank, column)
        for col, h in enumerate(headers):
            if not h or col in mapping.values():
                continue
            for rank, alias in enumerate(aliases):
                if h == alias or (len(alias) > 3 and h.startswith(alias + ' ')):
                    if best is None or rank < best[0]:
                        best = (rank, col)
                    break
        if best:
            mapping[fld] = best[1]
    if 'date' in mapping and 'desc' in mapping and (
        'amount' in mapping or 'debit' in mapping or 'credit' in mapping
    ):
        return mapping
    return None


def _cell(row: List[str], mapping: Dict[str, int], fld: str) -> str:
    idx = mapping.get(fld)
    if idx is None or idx >= len(row):
        return ''
    return (row[idx] or '').strip()


def _suffix_direction(raw: str) -> Optional[str]:
    m = re.search(r'\b(cr|dr)\b\.?\s*$', raw or '', re.IGNORECASE)
    if not m:
        return None
    return 'credit' if m.group(1).lower() == 'cr' else 'debit'


def _drcr_value(raw: str) -> Optional[str]:
    v = (raw or '').strip().lower()
    if v in ('dr', 'd', 'debit', 'withdrawal', 'dr.'):
        return 'debit'
    if v in ('cr', 'c', 'credit', 'deposit', 'cr.'):
        return 'credit'
    return None


def _build_txn(
    date_raw: str, desc: str, amount: float, direction: str, source: str,
    confidence: float, ref_cell: str = '', currency: Optional[str] = None,
    account: Optional[str] = None, balance: Optional[float] = None,
) -> Optional[ParsedTransaction]:
    d = ec.parse_date_str(date_raw)
    if not d or amount <= 0:
        return None
    narr = ec.parse_narration(desc)
    ref = ref_cell if ref_cell and sum(c.isdigit() for c in ref_cell) >= 4 else narr['reference_id']
    return ParsedTransaction(
        amount=round(amount, 2),
        transaction_date=d,
        direction=direction,
        source=source,
        description=desc,
        merchant_raw=narr['merchant_raw'],
        currency=currency,
        transaction_time=ec.find_time(date_raw) if ':' in date_raw else None,
        payment_method=narr['payment_method'],
        reference_id=ref or None,
        account_masked=account,
        extraction_method='rules',
        extraction_confidence=confidence,
        vpa=narr['vpa'],
        counterparty_hint=narr['counterparty_hint'],
        balance_after=round(balance, 2) if balance is not None else None,
    )


def _parse_table(
    rows: List[List[str]], mapping: Dict[str, int], source: str, result: StatementResult,
    currency: Optional[str], account: Optional[str],
) -> None:
    """Rows after the header row. Appends to result.txns."""
    staged = []  # (row, date_raw, desc, signed_amount or None, explicit_direction, balance)
    for row in rows:
        if not any((c or '').strip() for c in row):
            continue
        result.rows_seen += 1
        date_raw = _cell(row, mapping, 'date')
        desc = re.sub(r'\s+', ' ', _cell(row, mapping, 'desc'))
        if _SKIP_LINE_RE.search(' '.join(c or '' for c in row)) and not ec.parse_date_str(date_raw):
            result.skipped += 1
            continue
        if not ec.parse_date_str(date_raw):
            # wrapped description continuing the previous row
            if staged and desc and not any(_cell(row, mapping, f) for f in ('amount', 'debit', 'credit')):
                staged[-1]['desc'] = (staged[-1]['desc'] + ' ' + desc).strip()
            else:
                result.skipped += 1
                if len(result.unparsed_samples) < 5 and any(ch.isdigit() for ch in ' '.join(row)):
                    result.unparsed_samples.append(' | '.join(c or '' for c in row)[:120])
            continue

        debit_raw, credit_raw = _cell(row, mapping, 'debit'), _cell(row, mapping, 'credit')
        amount_raw = _cell(row, mapping, 'amount')
        debit_v = ec.parse_amount_str(debit_raw)
        credit_v = ec.parse_amount_str(credit_raw)
        amount_v = ec.parse_amount_str(amount_raw)

        explicit, value = None, None
        if debit_v and abs(debit_v) > 0:
            explicit, value = 'debit', abs(debit_v)
        elif credit_v and abs(credit_v) > 0:
            explicit, value = 'credit', abs(credit_v)
        elif amount_v is not None and amount_v != 0:
            value = amount_v
            explicit = _drcr_value(_cell(row, mapping, 'drcr')) or _suffix_direction(amount_raw)
        if value is None:
            balance = ec.parse_amount_str(_cell(row, mapping, 'balance'))
            if balance is not None:
                # zero-amount row (e.g. OPENING) still anchors the running balance
                staged.append({'date_raw': date_raw, 'desc': desc, 'value': 0.0, 'explicit': None,
                               'balance': balance, 'ref': '', 'anchor': True})
            result.skipped += 1
            continue
        staged.append({
            'date_raw': date_raw, 'desc': desc, 'value': value, 'explicit': explicit,
            'balance': ec.parse_amount_str(_cell(row, mapping, 'balance')),
            'ref': _cell(row, mapping, 'ref'),
        })

    _resolve_directions(staged, result.is_card_statement)
    for s in staged:
        if s.get('anchor'):
            continue
        txn = _build_txn(
            s['date_raw'], s['desc'], abs(s['value']), s['direction'], source,
            s['confidence'], s['ref'], currency, account, s.get('balance'),
        )
        if txn:
            result.txns.append(txn)
        else:
            result.skipped += 1


def _resolve_directions(staged: List[Dict], is_card: bool) -> None:
    """Fill 'direction' and 'confidence' on staged rows (see module docstring)."""
    # Running-balance delta: works for either chronological order
    if any(s['balance'] is not None for s in staged):
        dates = [ec.parse_date_str(s['date_raw']) for s in staged]
        newest_first = len(dates) > 1 and dates[0] and dates[-1] and dates[0] > dates[-1]
        for i, s in enumerate(staged):
            if s['explicit'] or s['balance'] is None:
                continue
            j = i + 1 if newest_first else i - 1  # the row just before this one in time
            if 0 <= j < len(staged) and staged[j]['balance'] is not None:
                delta = s['balance'] - staged[j]['balance']
                if abs(abs(delta) - abs(s['value'])) < 0.01:
                    s['explicit_balance'] = 'credit' if delta > 0 else 'debit'

    has_negative = any(s['value'] < 0 for s in staged if not s['explicit'])
    for s in staged:
        if s.get('anchor'):
            s['direction'], s['confidence'] = 'debit', 0.0
        elif s['explicit']:
            s['direction'], s['confidence'] = s['explicit'], 0.95
        elif s.get('explicit_balance'):
            s['direction'], s['confidence'] = s['explicit_balance'], 0.9
        elif is_card:
            # card statements: charges positive, payments/refunds negative
            s['direction'], s['confidence'] = ('credit' if s['value'] < 0 else 'debit'), 0.85
        elif has_negative:
            # bank exports with one signed column: money out is negative
            s['direction'], s['confidence'] = ('debit' if s['value'] < 0 else 'credit'), 0.8
        else:
            # all-positive single column = a spend list (the app's original CSV format)
            s['direction'], s['confidence'] = 'debit', 0.6


def _detect_currency(text: str) -> Optional[str]:
    return 'INR' if re.search(r'₹|\binr\b|\brs\.?(?=\s|\d|\))', text or '', re.IGNORECASE) else None


# ------------------------------------------------------------
# CSV
# ------------------------------------------------------------

def extract_csv(content: bytes) -> StatementResult:
    text = content.decode('utf-8-sig', errors='ignore')
    result = StatementResult(raw_text=text)
    try:
        rows = list(csv.reader(io.StringIO(text)))
    except csv.Error:
        return result

    header_idx, mapping = None, None
    for i, row in enumerate(rows[:30]):
        mapping = _map_header(row)
        if mapping:
            header_idx = i
            break
    if header_idx is None:
        return result

    preamble = '\n'.join(','.join(r) for r in rows[:header_idx + 1])
    result.is_card_statement = bool(_CARD_STATEMENT_RE.search(preamble))
    currency = _detect_currency(preamble) or _detect_currency(text[:5000])
    account = ec.find_account(preamble) if header_idx else None
    _parse_table(rows[header_idx + 1:], mapping, 'csv', result, currency, account)
    return result


# ------------------------------------------------------------
# PDF
# ------------------------------------------------------------

def _parse_text_lines(text: str, result: StatementResult, currency: Optional[str], account: Optional[str]) -> None:
    staged = []
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        hit = ec.find_date(line)
        starts_with_date = bool(hit and hit[1] == 0)
        if not starts_with_date:
            if staged and not _SKIP_LINE_RE.search(line) and not _TRAILING_AMOUNTS_RE.search(line) \
                    and staged[-1].get('wraps', 0) < 2 and len(line) < 80:
                staged[-1]['desc'] += ' ' + line
                staged[-1]['wraps'] = staged[-1].get('wraps', 0) + 1
            continue
        result.rows_seen += 1
        if _SKIP_LINE_RE.search(line):
            result.skipped += 1
            continue
        tail = _TRAILING_AMOUNTS_RE.search(line[hit[2]:])
        if not tail:
            result.skipped += 1
            if len(result.unparsed_samples) < 5:
                result.unparsed_samples.append(line[:120])
            continue
        amounts_raw = re.findall(
            r'-?(?:₹|rs\.?|inr)?\s*-?\(?\d{1,3}(?:,\d{2,3})*\.\d{2}\)?(?:\s*(?:cr|dr)\b\.?)?',
            tail.group(1), re.IGNORECASE,
        )
        desc = line[hit[2]:hit[2] + tail.start()].strip()
        # a second date right after the first is a value date — drop it
        second = ec.find_date(desc)
        if second and second[1] == 0:
            desc = desc[second[2]:].strip()
        if not desc or not amounts_raw:
            result.skipped += 1
            continue
        first = amounts_raw[0]
        value = ec.parse_amount_str(first)
        balance = ec.parse_amount_str(amounts_raw[-1]) if len(amounts_raw) >= 2 else None
        staged.append({
            'date_raw': line[:hit[2]], 'desc': desc, 'value': value,
            'explicit': _suffix_direction(first), 'balance': balance, 'ref': '',
        })

    staged = [s for s in staged if s['value']]
    _resolve_directions(staged, result.is_card_statement)
    for s in staged:
        txn = _build_txn(s['date_raw'], s['desc'], abs(s['value']), s['direction'], 'pdf',
                         min(s['confidence'], 0.85), '', currency, account, s.get('balance'))
        if txn:
            result.txns.append(txn)
        else:
            result.skipped += 1


def extract_pdf(content: bytes) -> StatementResult:
    import pdfplumber

    result = StatementResult()
    text_parts, tables = [], []
    with pdfplumber.open(io.BytesIO(content)) as pdf:
        for page in pdf.pages:
            text_parts.append(page.extract_text() or '')
            try:
                tables.extend(page.extract_tables() or [])
            except Exception:
                pass
    full_text = '\n'.join(text_parts).strip()
    result.raw_text = full_text
    if not full_text and not tables:
        return result

    head = full_text[:3000]
    result.is_card_statement = bool(_CARD_STATEMENT_RE.search(head))
    currency = _detect_currency(head)
    account = ec.find_account(head)

    # 1. Tables. A table without its own header (continuation page) reuses the last one.
    mapping, ncols = None, None
    for table in tables:
        rows = [[(c or '').replace('\n', ' ') for c in r] for r in table if r]
        start = None
        for i, row in enumerate(rows[:5]):
            m = _map_header(row)
            if m:
                mapping, ncols, start = m, len(row), i + 1
                break
        if start is None and mapping and rows and len(rows[0]) == ncols:
            start = 0
        if start is not None:
            _parse_table(rows[start:], mapping, 'pdf', result, currency, account)

    # 2. Plain-text lines, when tables gave nothing
    if not result.txns:
        result.rows_seen = result.skipped = 0
        result.unparsed_samples = []
        _parse_text_lines(full_text, result, currency, account)
    return result
