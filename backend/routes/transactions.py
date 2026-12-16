import os
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
for p in [PROJECT_ROOT, DATA_INGESTION]:
    if p not in sys.path:
        sys.path.insert(0, p)

from datetime import datetime, timezone
from fastapi import APIRouter, HTTPException, Query, Depends
from backend.middleware.auth_middleware import get_current_user
from typing import Optional, Literal, List
from pydantic import BaseModel, Field
from db_client import supabase
from backend.pipelines.transaction import CATEGORIES
from backend.pipelines import categorize

router = APIRouter()


class TransactionCreate(BaseModel):
    raw_text: str
    source: str = "api"


class CategoryUpdate(BaseModel):
    category: str
    # Also re-label this user's other transactions from the same merchant
    # (except ones they already corrected by hand) and remember the choice
    # for future imports.
    apply_to_merchant: bool = True


class ReviewAction(BaseModel):
    action: Literal['confirm', 'dismiss', 'correct', 'remove_duplicate']
    category: Optional[str] = None
    merchant_name: Optional[str] = Field(default=None, min_length=1, max_length=60)
    apply_to_merchant: bool = True


REVIEW_COLUMNS = (
    'id, raw_text, amount, direction, category, category_source, category_confidence, '
    'transaction_date, source, merchant_key, counterparty_type, merchant_raw, '
    'merchant_match_method, merchant_confidence, review_status, review_reasons, '
    'review_details, duplicate_of, refund_of, is_refund, description'
)


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _owned(transaction_id: str, user_id: str, columns: str = 'id, merchant_key') -> dict:
    found = (
        supabase.table('raw_transactions').select(columns)
        .eq('id', transaction_id).eq('user_id', user_id).execute()
    )
    if not found.data:
        raise HTTPException(status_code=404, detail="Transaction not found")
    return found.data[0]


def _resolve_reason(user_id: str, rows: List[dict], reason: str) -> None:
    """Drop one review reason from rows; a row left with none counts as corrected."""
    for r in rows:
        reasons = [x for x in (r.get('review_reasons') or []) if x != reason]
        if reasons == (r.get('review_reasons') or []):
            continue
        update = {'review_reasons': reasons}
        if not reasons and r.get('review_status') == 'pending':
            update.update({'review_status': 'corrected', 'reviewed_at': _now()})
        supabase.table('raw_transactions').update(update) \
            .eq('id', r['id']).eq('user_id', user_id).execute()


def _apply_category(user_id: str, transaction_id: str, category: str, apply_to_merchant: bool) -> dict:
    """Shared by PATCH /{id} and the Review inbox 'correct' action."""
    category = (category or '').strip().lower()
    if category not in CATEGORIES:
        raise HTTPException(
            status_code=400,
            detail=f"Unknown category '{category}'. Use one of: {', '.join(CATEGORIES)}",
        )
    merchant_key = _owned(transaction_id, user_id)['merchant_key']

    manual = {'category': category, 'category_source': 'user', 'category_confidence': 1.0}
    supabase.table('raw_transactions').update(manual) \
        .eq('id', transaction_id).eq('user_id', user_id).execute()

    also_updated = 0
    if apply_to_merchant and merchant_key:
        categorize.save_override(user_id, merchant_key, category)
        others = (
            supabase.table('raw_transactions')
            .update(manual)
            .eq('user_id', user_id)
            .eq('merchant_key', merchant_key)
            .neq('id', transaction_id)
            .or_('category_source.is.null,category_source.neq.user')
            .execute()
        )
        also_updated = len(others.data or [])

    # The category is now the user's own: it is no longer "uncertain".
    try:
        q = supabase.table('raw_transactions').select('id, review_status, review_reasons') \
            .eq('user_id', user_id).contains('review_reasons', ['uncertain_category'])
        q = q.eq('merchant_key', merchant_key) if (apply_to_merchant and merchant_key) else q.eq('id', transaction_id)
        _resolve_reason(user_id, q.execute().data or [], 'uncertain_category')
    except Exception as e:
        print(f"Review flag update skipped: {e}")  # migration 002 not applied

    return {
        "id": transaction_id,
        "category": category,
        "merchant_key": merchant_key,
        "also_updated": also_updated,
        "remembered_for_future": bool(apply_to_merchant and merchant_key),
    }


def _rename_merchant(user_id: str, transaction_id: str, name: str, apply_to_merchant: bool) -> dict:
    name = ' '.join(name.split())
    if not name:
        raise HTTPException(status_code=400, detail="Merchant name can't be blank.")
    merchant_key = _owned(transaction_id, user_id)['merchant_key']
    q = supabase.table('raw_transactions').update({'raw_text': name}).eq('user_id', user_id)
    if apply_to_merchant and merchant_key:
        categorize.save_override(user_id, merchant_key, display_name=name)
        renamed = q.eq('merchant_key', merchant_key).execute()
    else:
        renamed = q.eq('id', transaction_id).execute()
    try:
        rows = supabase.table('raw_transactions').select('id, review_status, review_reasons') \
            .eq('user_id', user_id).contains('review_reasons', ['unknown_merchant'])
        rows = rows.eq('merchant_key', merchant_key) if (apply_to_merchant and merchant_key) else rows.eq('id', transaction_id)
        _resolve_reason(user_id, rows.execute().data or [], 'unknown_merchant')
    except Exception as e:
        print(f"Review flag update skipped: {e}")
    return {"merchant_name": name, "renamed": len(renamed.data or [])}


def _drop_unsent_roundups(user_id: str, transaction_ids: List[str]) -> None:
    """Deleted transactions' round-ups go too — unless that money was already reserved or transferred."""
    ids = [i for i in transaction_ids if i]
    try:
        for i in range(0, len(ids), 200):
            supabase.table('roundups').delete().eq('user_id', user_id) \
                .in_('transaction_id', ids[i:i + 200]).is_('transfer_id', 'null').execute()
    except Exception as e:
        print(f"Round-up cleanup skipped: {e}")


def _drop_unsent_roundup(user_id: str, transaction_id: str) -> None:
    _drop_unsent_roundups(user_id, [transaction_id])


def _refresh_roundups(user_id: str) -> None:
    """Best effort: round up transactions that just became eligible."""
    try:
        from backend.services.roundup_service import RoundUpService
        RoundUpService.process_all_transactions(user_id)
    except Exception as e:
        print(f"Round-up processing skipped: {e}")


@router.get("/", summary="Get all transactions")
def get_all_transactions(
    limit: int = Query(default=100, le=500, description="Max number of transactions"),
    source: Optional[str] = Query(default=None, description="Filter by source: csv, sms, api"),
    processed: Optional[bool] = Query(default=None, description="Filter by processed status"),
    direction: Optional[str] = Query(default=None, description="Filter by direction: debit, credit"),
    user: dict = Depends(get_current_user),
):
    try:
        query = (
            supabase.table('raw_transactions')
            .select('*')
            .eq('user_id', user["id"])
        )
        if source:
            query = query.eq('source', source)
        if direction in ('debit', 'credit'):
            query = query.eq('direction', direction)
        if processed is not None:
            query = query.eq('processed', processed)
        query = query.order('transaction_date', desc=True).limit(limit)
        response = query.execute()
        return {
            "transactions": response.data,
            "count": len(response.data),
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/review", summary="Transactions flagged for review")
def get_review_inbox(
    limit: int = Query(default=100, ge=1, le=500),
    user: dict = Depends(get_current_user),
):
    """Unknown merchants, uncertain categories, possible duplicates, unmatched
    refunds and suspicious recurring charges that still need a decision."""
    try:
        rows = (
            supabase.table('raw_transactions').select(REVIEW_COLUMNS)
            .eq('user_id', user["id"]).eq('review_status', 'pending')
            .order('transaction_date', desc=True).limit(limit)
            .execute().data or []
        )
    except Exception as e:
        if 'review_status' in str(e) or 'column' in str(e):
            raise HTTPException(status_code=503, detail="Run backend/migrations/002_feature_enhancements.sql first.")
        raise HTTPException(status_code=500, detail=str(e))
    counts: dict = {}
    for r in rows:
        for reason in r.get('review_reasons') or []:
            counts[reason] = counts.get(reason, 0) + 1
    return {"transactions": rows, "count": len(rows), "by_reason": counts}


@router.post("/{transaction_id}/review", summary="Resolve a flagged transaction")
def review_transaction(
    transaction_id: str,
    body: ReviewAction,
    user: dict = Depends(get_current_user),
):
    """
    confirm          — it's correct as shown (for a possible duplicate: keep both)
    dismiss          — ignore the flag
    correct          — fix category and/or merchant name (optionally for the whole merchant)
    remove_duplicate — delete this row; only allowed when it was flagged as a duplicate
    """
    uid = user["id"]
    try:
        row = _owned(transaction_id, uid, 'id, merchant_key, duplicate_of, review_status, review_reasons')
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=503, detail=f"Run backend/migrations/002_feature_enhancements.sql first. ({e})")

    try:
        if body.action == 'remove_duplicate':
            if not row.get('duplicate_of'):
                raise HTTPException(status_code=400, detail="This transaction isn't flagged as a duplicate.")
            original = supabase.table('raw_transactions').select('id') \
                .eq('id', row['duplicate_of']).eq('user_id', uid).execute().data
            if not original:
                raise HTTPException(status_code=409, detail="The matching transaction no longer exists, so this one was kept.")
            _drop_unsent_roundup(uid, transaction_id)
            supabase.table('raw_transactions').delete().eq('id', transaction_id).eq('user_id', uid).execute()
            return {"id": transaction_id, "action": "remove_duplicate", "deleted": True}

        result = {"id": transaction_id, "action": body.action}
        if body.action == 'correct':
            if not body.category and not body.merchant_name:
                raise HTTPException(status_code=400, detail="Give a category and/or a merchant name to correct.")
            if body.category:
                result.update(_apply_category(uid, transaction_id, body.category, body.apply_to_merchant))
            if body.merchant_name:
                result.update(_rename_merchant(uid, transaction_id, body.merchant_name, body.apply_to_merchant))
            status = 'corrected'
        else:
            status = 'confirmed' if body.action == 'confirm' else 'dismissed'

        supabase.table('raw_transactions').update({'review_status': status, 'reviewed_at': _now()}) \
            .eq('id', transaction_id).eq('user_id', uid).execute()
        if row.get('duplicate_of') and row.get('review_status') == 'pending':
            # A held-back possible duplicate is now a real spend: round it up.
            _refresh_roundups(uid)
        result["review_status"] = status
        return result
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/{transaction_id}", summary="Get single transaction by ID")
def get_transaction(
    transaction_id: str,
    user: dict = Depends(get_current_user),
):
    try:
        response = supabase.table('raw_transactions') \
            .select('*') \
            .eq('id', transaction_id) \
            .eq('user_id', user["id"]) \
            .execute()
        if not response.data:
            raise HTTPException(status_code=404, detail="Transaction not found")
        return response.data[0]
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/", summary="Create new transaction")
def create_transaction(transaction: TransactionCreate, user: dict = Depends(get_current_user)):
    # Previously unauthenticated and saved without a user_id.
    if not transaction.raw_text or not transaction.raw_text.strip():
        raise HTTPException(status_code=400, detail="raw_text is required")
    try:
        response = supabase.table('raw_transactions').insert({
            "user_id": user["id"],
            "raw_text": transaction.raw_text.strip()[:500],
            "source": transaction.source,
            "processed": False,
        }).execute()
        return {
            "message": "Transaction saved successfully",
            "data": response.data[0] if response.data else {},
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.patch("/{transaction_id}", summary="Correct a transaction's category")
def update_transaction_category(
    transaction_id: str,
    body: CategoryUpdate,
    user: dict = Depends(get_current_user),
):
    try:
        return _apply_category(user["id"], transaction_id, body.category, body.apply_to_merchant)
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.delete("/", summary="Delete transactions for the current user")
def delete_transactions(
    source: Optional[str] = Query(
        default=None,
        description="Only delete transactions from this source (csv, pdf, sms, receipt_scan). Omit to delete all.",
    ),
    user: dict = Depends(get_current_user),
):
    try:
        # Unsent round-ups of these rows go first; the FK would only null their link.
        ids, offset = [], 0
        while True:
            q = supabase.table('raw_transactions').select('id').eq('user_id', user["id"])
            if source:
                q = q.eq('source', source)
            batch = q.order('id').range(offset, offset + 999).execute().data or []
            ids.extend(r['id'] for r in batch)
            if len(batch) < 1000:
                break
            offset += 1000
        _drop_unsent_roundups(user["id"], ids)

        query = supabase.table('raw_transactions').delete().eq('user_id', user["id"])
        if source:
            query = query.eq('source', source)
        response = query.execute()
        return {"deleted": len(response.data)}
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.delete("/{transaction_id}", summary="Delete a single transaction")
def delete_transaction(
    transaction_id: str,
    user: dict = Depends(get_current_user),
):
    try:
        _drop_unsent_roundup(user["id"], transaction_id)
        response = (
            supabase.table('raw_transactions')
            .delete()
            .eq('id', transaction_id)
            .eq('user_id', user["id"])
            .execute()
        )
        if not response.data:
            raise HTTPException(status_code=404, detail="Transaction not found")
        return {"deleted": 1}
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/stats/summary", summary="Get transaction statistics")
def get_stats(user: dict = Depends(get_current_user)):
    # Previously counted every user's rows without authentication.
    try:
        total = supabase.table('raw_transactions').select('id').eq('user_id', user["id"]).execute()
        processed = supabase.table('raw_transactions') \
            .select('id').eq('user_id', user["id"]).eq('processed', True).execute()
        return {
            "total_transactions": len(total.data),
            "processed": len(processed.data),
            "unprocessed": len(total.data) - len(processed.data),
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))

@router.get("/summary/monthly", summary="Get current month spending summary")
def get_monthly_summary(user: dict = Depends(get_current_user)):
    """
    Returns aggregated spending data for the current month.
    Used by the Home tab hero card.
    """
    from datetime import date
    try:
        today = date.today()
        first_of_month = today.replace(day=1).isoformat()

        # Fetch this month's transactions with amount data
        from backend.services.budget_coach import BudgetCoach, counted_debit

        def fetch(columns):
            return (
                supabase.table('raw_transactions')
                .select(columns)
                .eq('user_id', user["id"])
                .eq('direction', 'debit')
                .gte('transaction_date', first_of_month)
                .execute()
            ).data or []
        try:
            txs = fetch('id, raw_text, amount, category, transaction_date, direction, merchant_key, '
                        'duplicate_of, review_status')
        except Exception:
            txs = fetch('id, raw_text, amount, category, transaction_date, direction, merchant_key')
        # Same rule as Budget Coach: card bill payments, savings transfers and
        # unresolved duplicates are not spending.
        excluded = BudgetCoach.savings_transfer_ids(user["id"])
        txs = [t for t in txs if counted_debit(t, excluded)]

        # Aggregate
        total_spent = sum((t.get('amount') or 0) for t in txs)
        transaction_count = len(txs)

        # Category breakdown
        by_category: dict[str, float] = {}
        for t in txs:
            cat = (t.get('category') or 'other').lower()
            by_category[cat] = by_category.get(cat, 0) + (t.get('amount') or 0)

        # Top merchant (by total amount)
        by_merchant: dict[str, float] = {}
        for t in txs:
            m = (t.get('raw_text') or 'Unknown').strip()
            if not m:
                continue
            by_merchant[m] = by_merchant.get(m, 0) + (t.get('amount') or 0)
        top_merchant = None
        if by_merchant:
            name, amt = max(by_merchant.items(), key=lambda kv: kv[1])
            top_merchant = {
                "name": name[0].upper() + name[1:] if name else "",
                "amount": round(amt, 2),
            }

        # Daily average
        day_of_month = today.day
        daily_avg = total_spent / day_of_month if day_of_month > 0 else 0

        return {
            "month": today.month,
            "year": today.year,
            "month_name": today.strftime("%B"),
            "total_spent": round(total_spent, 2),
            "transaction_count": transaction_count,
            "daily_average": round(daily_avg, 2),
            "top_merchant": top_merchant,
            "by_category": {k: round(v, 2) for k, v in by_category.items()},
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))

