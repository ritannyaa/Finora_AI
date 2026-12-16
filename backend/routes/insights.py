import os
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
for p in [PROJECT_ROOT, DATA_INGESTION]:
    if p not in sys.path:
        sys.path.insert(0, p)

from datetime import date, datetime
from dateutil.relativedelta import relativedelta

from fastapi import APIRouter, Depends, HTTPException, Query
from typing import Optional
from backend.middleware.auth_middleware import get_current_user
from backend.services.budget_coach import BudgetCoach
from backend.services.subscription_killer import SubscriptionKiller
from db_client import supabase

router = APIRouter()


def _user_subscriptions(user_id: str) -> list:
    """Real per-user subscriptions. Prefers ones the user has already
    reviewed via the Subscription Killer tab (non-cancelled); falls
    back to a read-only detection pass over their transactions if
    they've never visited that tab, so scoring doesn't depend on
    having saved anything."""
    subs = SubscriptionKiller.get_user_subscriptions(user_id)
    if not subs:
        subs = [{k: v for k, v in d.items() if k != 'suspicious_txn'}
                for d in SubscriptionKiller.detect_from_transactions(user_id)]
    return subs


def _monthly_subscription_cost(subs: list) -> float:
    """Monthly total of the user's subscriptions — same normalization as
    SubscriptionKiller.calculate_savings (weekly, monthly, quarterly, yearly)."""
    total = sum(
        SubscriptionKiller.monthly_equivalent(sub.get('estimated_amount') or 0, sub.get('interval_type'))
        for sub in subs
        if sub.get('kind', 'subscription') == 'subscription'
    )
    return round(total, 2)


def _last_six_months_spending(user_id: str) -> list:
    """Real month-by-month totals from the user's own transactions,
    oldest first — feeds the spending-consistency factor."""
    today = date.today()
    start = (today.replace(day=1) - relativedelta(months=5)).isoformat()

    response = (
        supabase.table('raw_transactions')
        .select('amount, transaction_date')
        .eq('user_id', user_id)
        .eq('direction', 'debit')
        .gte('transaction_date', start)
        .execute()
    )

    by_month: dict = {}
    for t in (response.data or []):
        tx_date = t.get('transaction_date')
        amount = t.get('amount') or 0
        if not tx_date:
            continue
        month_key = tx_date[:7]  # 'YYYY-MM'
        by_month[month_key] = by_month.get(month_key, 0) + amount

    return list(by_month.values())


def _anomaly_inputs(user_id: str) -> tuple:
    """This month's transaction amounts vs. the user's own longer
    history — the anomaly factor measures each user against their own
    baseline rather than a shared generic one."""
    first_of_month = date.today().replace(day=1).isoformat()

    this_month = (
        supabase.table('raw_transactions')
        .select('amount')
        .eq('user_id', user_id)
        .eq('direction', 'debit')
        .gte('transaction_date', first_of_month)
        .execute()
    )
    history = (
        supabase.table('raw_transactions')
        .select('amount')
        .eq('user_id', user_id)
        .eq('direction', 'debit')
        .lt('transaction_date', first_of_month)
        .execute()
    )

    this_months_amounts = [t['amount'] for t in (this_month.data or []) if t.get('amount')]
    historical_amounts = [t['amount'] for t in (history.data or []) if t.get('amount')]
    return this_months_amounts, historical_amounts


@router.get("/health-score", summary="Get financial health score")
def get_health_score(
    user: dict = Depends(get_current_user),
    total_spending: Optional[float] = Query(
        default=None, gt=0, description="Override total spending (rupees) — omit to use the user's real current-month spend"
    ),
    total_income: Optional[float] = Query(
        default=None, gt=0, description="Override total income (rupees) — omit to use the user's real monthly_income"
    ),
):
    try:
        from ai_models.model_training.financial_health_score import (
            calculate_health_score,
            get_improvement_tips,
        )

        if total_income is None:
            profile = (
                supabase.table('user_profiles')
                .select('monthly_income')
                .eq('id', user["id"])
                .maybe_single()
                .execute()
            )
            total_income = (profile.data or {}).get('monthly_income') or 0

        if not total_income or total_income <= 0:
            return {
                "needs_income": True,
                "message": "Add your monthly income to see your financial health score",
            }

        # Every sub-metric below treats "no data to judge" as "nothing wrong"
        # (e.g. zero spending scores as a perfect savings rate, no history
        # scores as perfectly consistent) — appropriate once a user has some
        # transaction history, but it means a brand-new user with zero
        # transactions ever otherwise gets a fully-computed "Excellent"
        # score. Guard against that explicitly rather than let it fall out
        # of the scoring math.
        has_transactions = bool(
            supabase.table('raw_transactions')
            .select('id')
            .eq('user_id', user["id"])
            .limit(1)
            .execute()
            .data
        )
        if not has_transactions:
            return {
                "needs_income": False,
                "needs_transactions": True,
                "message": "Add some transactions to see your financial health score",
            }

        if total_spending is None:
            first_of_month = date.today().replace(day=1).isoformat()
            spend_resp = (
                supabase.table('raw_transactions')
                .select('amount')
                .eq('user_id', user["id"])
                .eq('direction', 'debit')
                .gte('transaction_date', first_of_month)
                .execute()
            )
            total_spending = sum((t.get('amount') or 0) for t in (spend_resp.data or []))

        budget_status = BudgetCoach.get_full_budget_status(user["id"])
        subs = _user_subscriptions(user["id"])
        monthly_subscription_cost = _monthly_subscription_cost(subs)
        monthly_spending_list = _last_six_months_spending(user["id"])
        this_months_amounts, historical_amounts = _anomaly_inputs(user["id"])

        result = calculate_health_score(
            total_spending=total_spending,
            total_income=total_income,
            monthly_subscription_cost=monthly_subscription_cost,
            monthly_spending_list=monthly_spending_list,
            this_months_amounts=this_months_amounts,
            historical_amounts=historical_amounts,
            budget_status=budget_status,
        )
        tips = get_improvement_tips(result)

        return {
            "needs_income": False,
            "needs_transactions": False,
            "score": result["score"],
            "label": result["label"],
            "emoji": result["emoji"],
            "message": result["message"],
            "breakdown": result["breakdown"],
            "improvement_tips": tips,
            "subscriptions_found": len(subs),
            "input": {
                "total_spending": round(total_spending, 2),
                "total_income": round(total_income, 2),
                "monthly_subscription_cost": monthly_subscription_cost,
                "savings": round(total_income - total_spending, 2),
                "savings_percentage": round(
                    (total_income - total_spending) / total_income * 100, 1
                ),
            },
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/subscriptions", summary="Get all detected subscriptions")
def get_subscriptions(user: dict = Depends(get_current_user)):
    # Scoped to the signed-in user (the old global detector read every user's rows).
    try:
        subs = _user_subscriptions(user["id"])
        by_interval: dict = {}
        for s in subs:
            by_interval[s.get('interval_type') or 'irregular'] = by_interval.get(s.get('interval_type') or 'irregular', 0) + 1
        return {
            "total_subscriptions": len(subs),
            "by_interval": by_interval,
            "subscriptions": subs,
            "message": f"Found {len(subs)} potential subscriptions",
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/summary", summary="Get overall financial summary")
def get_summary(user: dict = Depends(get_current_user)):
    try:
        response = (
            supabase.table('raw_transactions')
            .select('source, processed')
            .eq('user_id', user["id"])
            .execute()
        )
        transactions = response.data or []

        sources = {}
        for t in transactions:
            src = t.get('source', 'unknown')
            sources[src] = sources.get(src, 0) + 1

        processed_count = sum(1 for t in transactions if t.get('processed'))

        return {
            "total_transactions": len(transactions),
            "processed": processed_count,
            "unprocessed": len(transactions) - processed_count,
            "sources": sources,
            "message": f"You have {len(transactions)} total transactions recorded",
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/spending-by-category", summary="Get spending breakdown by category")
def get_spending_by_category(user: dict = Depends(get_current_user)):
    try:
        # Categories are assigned at import time (backend/pipelines/categorize.py)
        # and stored, so this reads them instead of re-predicting per row.
        response = (
            supabase.table('raw_transactions')
            .select('category')
            .eq('user_id', user["id"])
            .eq('direction', 'debit')
            .execute()
        )
        transactions = response.data or []

        category_totals: dict = {}
        for t in transactions:
            category = t.get('category') or 'other'
            category_totals[category] = category_totals.get(category, 0) + 1

        return {
            "category_breakdown": category_totals,
            "total_transactions": len(transactions),
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))