"""
File Import Service — orchestrates the transaction pipeline for every
import source (SMS, CSV, PDF):

    rule-based extraction  (backend/pipelines/extract_sms, extract_statement)
      -> AI extraction ONLY if rules found nothing, flagged + validated (ai_extract)
    -> merchant normalization  (merchants)
    -> validation              (transaction.validate)
    -> categorization          (categorize: overrides/aliases/cache/keywords first,
                                one batched AI call for the rest)
    -> dedup + save            (this file)

Extraction never depends on AI: if Groq is down, SMS/CSV/PDF still import,
and categories the rules can't settle are saved as 'pending'.
"""

import os
import re
import sys
from collections import Counter
from datetime import date, datetime, timedelta
from typing import Dict, List, Optional, Tuple

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase
from backend.pipelines.transaction import ParsedTransaction, validate, fingerprint_base
from backend.pipelines.extract_sms import extract_sms
from backend.pipelines.extract_statement import extract_csv, extract_pdf, StatementResult
from backend.pipelines.ai_extract import ai_extract
from backend.pipelines import merchants, categorize
from backend.pipelines.extract_common import mask_long_numbers

NEEDS_REVIEW_CONFIDENCE = 0.5
UNKNOWN_MERCHANT_CONFIDENCE = 0.5
DUPLICATE_WINDOW_DAYS = 2      # SMS date vs statement posting date can differ by a day or two
REFUND_LOOKBACK_DAYS = 90
_IN_CHUNK = 100  # values per PostgREST in_() filter
_PAGE = 1000     # PostgREST default max rows per request

MIGRATION_HINT = (
    "Database is missing the transaction pipeline columns. Run "
    "backend/migrations/001_transaction_pipeline.sql and 002_feature_enhancements.sql "
    "in the Supabase SQL editor."
)

REVIEW_REASONS = (
    'unknown_merchant', 'uncertain_category', 'ai_extracted',
    'possible_duplicate', 'unmatched_refund', 'suspicious_recurring',
)

_REFUND_RE = re.compile(
    r'\b(refund(?:ed)?|reversal|reversed|rev\b|chargeback|charge\s*back|cancell?ation\s+credit)',
    re.IGNORECASE,
)


# ------------------------------------------------------------
# Review flags — pure functions over already-loaded data (testable)
# ------------------------------------------------------------

def is_refund(txn: ParsedTransaction) -> bool:
    return txn.direction == 'credit' and bool(_REFUND_RE.search(f'{txn.description} {txn.merchant_raw or ""}'))


def _as_date(v) -> Optional[date]:
    if isinstance(v, date):
        return v
    try:
        return date.fromisoformat(str(v)[:10])
    except (TypeError, ValueError):
        return None


WEAK_IDENTITY_CONFIDENCE = 0.6


def _identity_unknown(merchant_key: Optional[str], counterparty_type: Optional[str],
                      confidence: Optional[float] = None) -> bool:
    """No identity, or one too weak to prove two rows are different payees
    (a gateway only, or a name read straight from noisy narration text)."""
    if not merchant_key or counterparty_type in (None, 'unknown', 'gateway'):
        return True
    return confidence is not None and float(confidence) < WEAK_IDENTITY_CONFIDENCE


def find_near_duplicate(txn: ParsedTransaction, candidates: List[Dict]) -> Optional[Dict]:
    """
    An existing row from a DIFFERENT source that is probably the same money
    movement: same direction and amount, a day or two apart, and either the
    same merchant or one side's merchant couldn't be identified. Two rows
    carrying different bank reference numbers are never the same payment.
    (Same-source rows on different days are separate purchases in one
    statement, so they are not compared.)
    """
    best, best_gap = None, None
    for c in candidates:
        if c.get('source') == txn.source or c.get('direction', 'debit') != txn.direction:
            continue
        if abs(float(c.get('amount') or 0) - txn.amount) >= 0.01:
            continue
        cd = _as_date(c.get('transaction_date'))
        if not cd:
            continue
        gap = abs((cd - txn.transaction_date).days)
        if gap > DUPLICATE_WINDOW_DAYS:
            continue
        if txn.reference_id and c.get('reference_id') and txn.reference_id != c.get('reference_id'):
            continue
        same_merchant = txn.merchant_key and c.get('merchant_key') == txn.merchant_key
        either_unknown = (
            _identity_unknown(txn.merchant_key, txn.counterparty_type, txn.merchant_confidence)
            or _identity_unknown(c.get('merchant_key'), c.get('counterparty_type'), c.get('merchant_confidence'))
        )
        if not (same_merchant or either_unknown):
            continue
        if best is None or gap < best_gap:
            best, best_gap = c, gap
    return best


def find_refund_origin(txn: ParsedTransaction, debits: List[Dict]) -> Optional[Dict]:
    """The purchase a refund most plausibly reverses: same merchant, at least
    the refunded amount, on or before the refund date (within 90 days).
    Prefers the closest amount, then the most recent purchase."""
    if not txn.merchant_key:
        return None
    start = txn.transaction_date - timedelta(days=REFUND_LOOKBACK_DAYS)
    options = []
    for d in debits:
        if d.get('direction', 'debit') != 'debit' or d.get('merchant_key') != txn.merchant_key:
            continue
        dd = _as_date(d.get('transaction_date'))
        amt = float(d.get('amount') or 0)
        if not dd or not (start <= dd <= txn.transaction_date) or amt + 0.01 < txn.amount:
            continue
        options.append((amt - txn.amount, -dd.toordinal(), d))
    if not options:
        return None
    options.sort(key=lambda o: (o[0], o[1]))
    return options[0][2]


def compute_review_flags(
    txn: ParsedTransaction,
    existing: List[Dict],
    batch_before: List[Dict],
    in_batch_repeat: bool,
) -> Tuple[List[str], Dict]:
    """
    Reasons this row needs a human look, plus details for the Review inbox.
    `existing` are rows already stored (with 'id'); `batch_before` are rows
    earlier in this same import (with 'fingerprint', no id yet).
    details['duplicate_of'] / details['refund_of'] hold {'id': ...} or
    {'fingerprint': ...} so the caller can link them after insert.
    """
    reasons: List[str] = []
    details: Dict = {}

    if txn.counterparty_type not in ('person', 'bank') and (
        txn.counterparty_type == 'unknown'
        or (txn.merchant_confidence or 0) < UNKNOWN_MERCHANT_CONFIDENCE
    ):
        reasons.append('unknown_merchant')
        details['unknown_merchant'] = {
            'method': txn.merchant_match_method, 'confidence': round(txn.merchant_confidence or 0, 2),
        }

    if txn.category_source == 'pending' or (txn.category_confidence or 0) < NEEDS_REVIEW_CONFIDENCE:
        reasons.append('uncertain_category')

    if txn.extraction_method == 'ai':
        reasons.append('ai_extracted')

    dup = find_near_duplicate(txn, existing)
    if dup:
        reasons.append('possible_duplicate')
        details['duplicate_of'] = {'id': dup['id']}
        details['possible_duplicate'] = {
            'source': dup.get('source'), 'date': str(dup.get('transaction_date'))[:10],
            'description': dup.get('raw_text'),
        }
    elif in_batch_repeat:
        first = next((b for b in batch_before if b.get('fingerprint_base') == fingerprint_base(txn)), None)
        reasons.append('possible_duplicate')
        details['possible_duplicate'] = {'same_import': True}
        if first:
            details['duplicate_of'] = {'fingerprint': first['fingerprint']}

    if is_refund(txn):
        origin = find_refund_origin(txn, existing) or find_refund_origin(txn, batch_before)
        if origin:
            details['refund_of'] = {'id': origin['id']} if origin.get('id') else {'fingerprint': origin['fingerprint']}
        else:
            reasons.append('unmatched_refund')

    return reasons, details


class FileImportService:
    """Entry points used by backend/routes/imports.py."""

    # ------------------------------------------------------------
    # Sources
    # ------------------------------------------------------------
    @staticmethod
    def parse_csv(content: bytes, user_id: str) -> Dict:
        try:
            result = extract_csv(content)
        except Exception as e:
            return {"success": False, "error": f"Could not read CSV: {e}"}
        return FileImportService._import_statement(result, 'csv', user_id)

    @staticmethod
    def parse_pdf(content: bytes, user_id: str) -> Dict:
        try:
            result = extract_pdf(content)
        except Exception as e:
            return {"success": False, "error": f"Could not read PDF: {e}"}
        if not result.raw_text and not result.txns:
            return {
                "success": False,
                "error": "No readable text found in this PDF (it may be a scanned image).",
            }
        return FileImportService._import_statement(result, 'pdf', user_id)

    @staticmethod
    def parse_sms(text: str, user_id: str, received_at: Optional[datetime] = None) -> Dict:
        received_at = received_at or datetime.now()
        result = extract_sms(text, received_at=received_at)

        if result.status == 'not_transaction':
            if result.reason == 'failed_payment':
                return FileImportService._record_failed_payment(result, user_id, received_at)
            return {
                "success": False,
                "error": "This doesn't look like a completed transaction alert.",
                "reason": result.reason,
            }

        ai_used = False
        if result.status == 'ok':
            txns = [result.txn]
        else:
            txns, error, _ = ai_extract(text, 'sms', user_id, received_at=received_at)
            if error:
                print(f"SMS AI fallback failed: {error}")
            if not txns:
                return {
                    "success": False,
                    "error": "Couldn't read the amount or direction in this message.",
                    "reason": result.reason,
                }
            txns, ai_used = txns[:1], True

        outcome = FileImportService._process(txns, user_id)
        outcome["ai_extracted"] = 1 if ai_used else 0
        saved = outcome.pop("_txns", [])
        if saved:
            t = saved[0]
            outcome["transaction"] = {
                "description": t.display_name,
                "merchant": t.merchant,
                "amount": t.amount,
                "direction": t.direction,
                "category": t.category,
                "date": t.transaction_date.isoformat(),
            }
        outcome["duplicate"] = outcome["imported"] == 0 and outcome["duplicates_skipped"] > 0
        return outcome

    @staticmethod
    def _record_failed_payment(result, user_id: str, received_at: datetime) -> Dict:
        """A declined/failed payment is never stored as a transaction, but if it
        was for a known recurring payment, that subscription is marked failed."""
        n = merchants.normalize(result.failed_merchant_raw, '', result.failed_vpa)
        matched = None
        if n.merchant_key:
            try:
                from backend.services.subscription_killer import SubscriptionKiller
                matched = SubscriptionKiller.record_failed_payment(
                    user_id, n.merchant_key, result.failed_amount, received_at,
                )
            except Exception as e:
                print(f"Failed-payment link skipped: {e}")
        return {
            "success": False,
            "error": "This payment failed, so it wasn't added as a transaction.",
            "reason": "failed_payment",
            "failed_payment": {
                "merchant": n.merchant,
                "amount": result.failed_amount,
                "subscription_flagged": bool(matched),
            },
        }

    # ------------------------------------------------------------
    # Statement flow (CSV / PDF)
    # ------------------------------------------------------------
    @staticmethod
    def _import_statement(result: StatementResult, source: str, user_id: str) -> Dict:
        txns = result.txns
        ai_count = 0
        if not txns and result.raw_text.strip():
            # Rules didn't recognize this layout -> flagged AI fallback
            txns, error, rejected = ai_extract(result.raw_text, source, user_id)
            if error:
                print(f"{source.upper()} AI fallback failed: {error}")
            ai_count = len(txns)
            if not txns:
                return {
                    "success": False,
                    "error": f"This {source.upper()} layout isn't recognized yet and no transactions could be read.",
                    "unparsed_samples": result.unparsed_samples,
                }

        if not txns:
            return {"success": False, "error": f"No transactions could be recognized in this {source.upper()}."}

        outcome = FileImportService._process(txns, user_id)
        outcome.pop("_txns", None)
        outcome["ai_extracted"] = ai_count
        outcome["skipped_rows"] = result.skipped
        outcome["unparsed_samples"] = result.unparsed_samples
        return outcome

    # ------------------------------------------------------------
    # Shared: normalize -> validate -> categorize -> dedup -> save
    # ------------------------------------------------------------
    @staticmethod
    def _process(txns: List[ParsedTransaction], user_id: str) -> Dict:
        valid: List[ParsedTransaction] = []
        invalid = 0
        for t in txns:
            merchants.apply(t)
            if validate(t):
                print(f"Rejected row ({', '.join(t.errors)}): {t.description[:80]}")
                invalid += 1
            else:
                valid.append(t)

        if valid:
            try:
                categorize.apply_display_overrides(valid, user_id)
            except Exception as e:
                print(f"Merchant rename lookup skipped: {e}")
        stats = categorize.categorize_batch(valid, user_id) if valid else {}
        for t in valid:
            validate(t)  # coerces any out-of-enum category to 'other'

        save = FileImportService._save_rows(valid, user_id)
        if save.get("error"):
            return {"success": False, "error": save["error"]}

        saved: List[ParsedTransaction] = save["saved"]
        if saved:
            FileImportService._after_import(user_id, saved, save.get("ids", {}))
        return {
            "success": True,
            "imported": len(saved),
            "duplicates_skipped": save["duplicates"],
            "failed": invalid + save["failed"],
            "total_found": len(txns),
            "debits_imported": sum(1 for t in saved if t.direction == 'debit'),
            "credits_imported": sum(1 for t in saved if t.direction == 'credit'),
            "needs_review": sum(1 for t in saved if getattr(t, 'review_reasons', None)),
            "review_breakdown": dict(Counter(
                r for t in saved for r in (getattr(t, 'review_reasons', None) or [])
            )),
            "categorization": stats,
            "_txns": saved,
        }

    @staticmethod
    def _existing(column: str, values: List[str], user_id: str) -> set:
        found = set()
        values = [v for v in values if v]
        for i in range(0, len(values), _IN_CHUNK):
            chunk = values[i:i + _IN_CHUNK]
            rows = (
                supabase.table('raw_transactions')
                .select(column)
                .eq('user_id', user_id)
                .in_(column, chunk)
                .execute().data or []
            )
            found.update(r[column] for r in rows if r.get(column))
        return found

    @staticmethod
    def _after_import(user_id: str, saved: List[ParsedTransaction], ids: Dict[str, str]) -> None:
        """Keep the features that read transactions in step. Never fails the import."""
        try:
            from backend.services.roundup_service import RoundUpService
            RoundUpService.reconcile_imported(user_id, [
                {'id': ids.get(t._fingerprint), 'amount': t.amount, 'direction': t.direction,
                 'transaction_date': t.transaction_date.isoformat(), 'vpa': t.vpa,
                 'payment_method': t.payment_method, 'description': t.description}
                for t in saved if ids.get(getattr(t, '_fingerprint', None))
            ])
        except Exception as e:
            print(f"Savings reconciliation skipped: {e}")
        try:
            # After reconciliation, so a debit that IS a savings transfer is
            # excluded. Rounds up new debits at the goal's current interval and
            # reverses fully refunded ones; a no-op without an active goal.
            from backend.services.roundup_service import RoundUpService
            RoundUpService.process_all_transactions(user_id)
        except Exception as e:
            print(f"Round-up processing skipped: {e}")
        try:
            from backend.services.subscription_killer import SubscriptionKiller
            SubscriptionKiller.refresh(user_id)
        except Exception as e:
            print(f"Subscription refresh skipped: {e}")
        try:
            # After the subscription refresh, so new bills aren't flagged as unusual.
            from backend.services.financial_anomalies import FinancialAlerts
            new_ids = [ids[t._fingerprint] for t in saved if ids.get(getattr(t, '_fingerprint', None))]
            if new_ids:
                FinancialAlerts.scan(user_id, transaction_ids=new_ids)
        except Exception as e:
            print(f"Anomaly scan skipped: {e}")

    @staticmethod
    def _fetch_window(user_id: str, start: date, end: date) -> List[Dict]:
        """Rows in a date window, paged past PostgREST's 1000-row cap."""
        rows, offset = [], 0
        while True:
            batch = (
                supabase.table('raw_transactions')
                .select('id, raw_text, amount, transaction_date, direction, source, '
                        'merchant_key, counterparty_type, merchant_confidence, reference_id')
                .eq('user_id', user_id)
                .gte('transaction_date', start.isoformat())
                .lte('transaction_date', end.isoformat())
                .order('transaction_date')
                .range(offset, offset + _PAGE - 1)
                .execute().data or []
            )
            rows.extend(batch)
            if len(batch) < _PAGE:
                return rows
            offset += _PAGE

    @staticmethod
    def _row(t: ParsedTransaction, user_id: str, fingerprint: str) -> Dict:
        details = dict(getattr(t, 'review_details', None) or {})
        links = {k: details.pop(k, None) for k in ('duplicate_of', 'refund_of')}
        reasons = list(getattr(t, 'review_reasons', None) or [])
        return {
            'user_id': user_id,
            'raw_text': t.display_name,
            'amount': t.amount,
            'category': t.category,
            'transaction_date': t.transaction_date.isoformat(),
            'source': t.source,
            'processed': True,
            'fingerprint': fingerprint,
            'direction': t.direction,
            'currency': t.currency,
            'merchant_key': t.merchant_key,
            'counterparty_type': t.counterparty_type,
            'payment_method': t.payment_method,
            'reference_id': t.reference_id,
            'account_masked': t.account_masked,
            'description': mask_long_numbers(t.description)[:500],
            'transaction_time': t.transaction_time.isoformat() if t.transaction_time else None,
            'extraction_method': t.extraction_method,
            'category_confidence': t.category_confidence,
            'category_source': t.category_source,
            # merchant identity
            'merchant_raw': (mask_long_numbers(t.merchant_raw)[:200] if t.merchant_raw else None),
            'merchant_match_method': t.merchant_match_method,
            'merchant_confidence': round(t.merchant_confidence or 0, 2),
            'balance_after': t.balance_after,
            # review inbox
            'review_status': 'pending' if reasons else None,
            'review_reasons': reasons,
            'review_details': details or None,
            'is_refund': is_refund(t),
            'duplicate_of': (links['duplicate_of'] or {}).get('id'),
            'refund_of': (links['refund_of'] or {}).get('id'),
        }

    @staticmethod
    def _save_rows(txns: List[ParsedTransaction], user_id: str) -> Dict:
        """
        Dedup, then insert. A row is a duplicate if:
          * its reference_id already exists for this user, or
          * its fingerprint already exists. Fingerprint = normalized merchant +
            amount + date + direction + occurrence number within this import, so
            two genuine identical rides on one day are both kept, while
            re-importing the same file (or the SMS + statement of one purchase)
            is skipped.
        """
        if not txns:
            return {"saved": [], "duplicates": 0, "failed": 0}

        occurrences: Counter = Counter()
        fingerprints = []
        for t in txns:
            base = fingerprint_base(t)
            occurrences[base] += 1
            fingerprints.append(f'{base}#{occurrences[base]}')

        try:
            existing_fps = FileImportService._existing('fingerprint', fingerprints, user_id)
            existing_refs = FileImportService._existing(
                'reference_id', [t.reference_id for t in txns if t.reference_id], user_id,
            )
        except Exception as e:
            if 'reference_id' in str(e) or 'PGRST' in str(e) or '42703' in str(e):
                return {"error": MIGRATION_HINT}
            raise

        # Rows around this import's dates: candidates for near-duplicates and
        # for the purchase a refund reverses. One windowed query per import.
        try:
            lo = min(t.transaction_date for t in txns) - timedelta(days=REFUND_LOOKBACK_DAYS)
            hi = max(t.transaction_date for t in txns) + timedelta(days=DUPLICATE_WINDOW_DAYS)
            window = FileImportService._fetch_window(user_id, lo, hi)
        except Exception as e:
            print(f"Review window lookup failed, flags limited to this import: {e}")
            window = []

        to_insert, pending, duplicates = [], [], 0
        seen_refs = set()
        batch_before: List[Dict] = []
        for t, fp in zip(txns, fingerprints):
            if fp in existing_fps or (t.reference_id and (t.reference_id in existing_refs or t.reference_id in seen_refs)):
                duplicates += 1
                continue
            if t.reference_id:
                seen_refs.add(t.reference_id)
            reasons, details = compute_review_flags(
                t, window, batch_before, in_batch_repeat=not fp.endswith('#1'),
            )
            t.review_reasons, t.review_details = reasons, details
            t._fingerprint = fp
            batch_before.append({
                'fingerprint': fp, 'fingerprint_base': fp.rsplit('#', 1)[0],
                'amount': t.amount, 'transaction_date': t.transaction_date,
                'direction': t.direction, 'merchant_key': t.merchant_key,
            })
            to_insert.append(FileImportService._row(t, user_id, fp))
            pending.append(t)

        saved, failed, ids = [], 0, {}
        if to_insert:
            try:
                resp = supabase.table('raw_transactions').insert(to_insert).execute()
                saved = pending
                ids = {r.get('fingerprint'): r.get('id') for r in (resp.data or [])}
            except Exception as e:
                msg = str(e)
                if 'column' in msg and ('schema cache' in msg or 'does not exist' in msg):
                    return {"error": MIGRATION_HINT}
                # One bad row shouldn't sink the whole import — retry individually
                print(f"Batch insert failed ({msg[:200]}); retrying row by row")
                for row, t in zip(to_insert, pending):
                    try:
                        resp = supabase.table('raw_transactions').insert(row).execute()
                        saved.append(t)
                        for r in resp.data or []:
                            ids[r.get('fingerprint')] = r.get('id')
                    except Exception as row_err:
                        print(f"Import row failed: {row_err}")
                        failed += 1

        FileImportService._link_within_batch(saved, ids, user_id)
        return {"saved": saved, "duplicates": duplicates, "failed": failed, "ids": ids}

    @staticmethod
    def _link_within_batch(saved: List[ParsedTransaction], ids: Dict[str, str], user_id: str) -> None:
        """duplicate_of / refund_of that point at another row of this same import
        only get an id after insert — fill them in now."""
        for t in saved:
            details = getattr(t, 'review_details', None) or {}
            update = {}
            for col in ('duplicate_of', 'refund_of'):
                ref = details.get(col) or {}
                target = ids.get(ref.get('fingerprint')) if ref.get('fingerprint') else None
                if target:
                    update[col] = target
            row_id = ids.get(getattr(t, '_fingerprint', None))
            if update and row_id:
                try:
                    supabase.table('raw_transactions').update(update) \
                        .eq('id', row_id).eq('user_id', user_id).execute()
                except Exception as e:
                    print(f"Linking {list(update)} failed: {e}")
