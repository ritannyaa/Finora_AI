"""
Budget Routes — CRUD + AI suggestions for budgets
"""

import os
import sys
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel, Field
from typing import Dict, List, Optional

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase
from backend.middleware.auth_middleware import get_current_user
from backend.services.budget_coach import BudgetCoach
from backend.services.ai_service import ai_assistant

router = APIRouter()


# ============================================
# REQUEST MODELS
# ============================================

class SaveBudgetRequest(BaseModel):
    budgets: Dict[str, float]  # {"food": 5000, "transport": 2500, ...}
    is_ai_suggested: bool = False


class CashFlowSettingsRequest(BaseModel):
    # Send a field to set it, send null to clear it, omit it to leave it unchanged.
    pay_day: Optional[int] = Field(default=None, ge=1, le=31)
    emergency_buffer: Optional[float] = Field(default=None, ge=0, le=100_000_000)
    manual_balance: Optional[float] = Field(default=None, ge=-100_000_000, le=1_000_000_000)


class AIBudgetRequest(BaseModel):
    # User can override profile values if they want
    monthly_income: Optional[float] = None
    lifestyle: Optional[str] = None
    location_type: Optional[str] = None
    goals: Optional[List[str]] = None


# ============================================
# ENDPOINTS
# ============================================

@router.get("/status")
def get_budget_status(user: dict = Depends(get_current_user)):
    """
    Get complete budget status for current month.
    Includes per-category progress, daily safe limits, status emojis.
    """
    try:
        status = BudgetCoach.get_full_budget_status(user["id"])
        return status
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/cash-flow")
def get_cash_flow(user: dict = Depends(get_current_user)):
    """Income timing, fixed vs variable spend, upcoming bills, balance, buffer and safe-to-spend."""
    try:
        return BudgetCoach.get_cash_flow(user["id"])
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/settings")
def update_cash_flow_settings(
    request: CashFlowSettingsRequest,
    user: dict = Depends(get_current_user)
):
    """Pay day, emergency buffer and a manually entered current balance."""
    fields = {k: getattr(request, k) for k in request.model_fields_set}
    result = BudgetCoach.update_cash_flow_settings(user["id"], fields)
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "Update failed"))
    return result


@router.post("/save")
def save_budgets(
    request: SaveBudgetRequest,
    user: dict = Depends(get_current_user)
):
    """
    Save or update budgets for current month.
    """
    from backend.pipelines.transaction import CATEGORIES
    unknown = [c for c in request.budgets if c.strip().lower() not in CATEGORIES]
    if unknown:
        raise HTTPException(status_code=400, detail=f"Unknown categories: {', '.join(unknown)}")
    if any(v is None or v < 0 or v > 100_000_000 for v in request.budgets.values()):
        raise HTTPException(status_code=400, detail="Budget amounts must be between 0 and 10 crore")

    result = BudgetCoach.save_budgets(
        user_id=user["id"],
        budgets_data=request.budgets,
        is_ai_suggested=request.is_ai_suggested,
    )
    
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "Save failed"))
    
    return {
        "message": f"Saved {result['saved']} category budgets",
        **result,
    }


@router.post("/ai-suggest")
def ai_suggest_budget(
    request: AIBudgetRequest,
    user: dict = Depends(get_current_user)
):
    """
    Use Groq AI to suggest personalized budget based on user profile.
    """
    # Get user profile if not provided. Only re-fetch when a value is
    # actually missing (None) — an empty `goals` list is a valid answer
    # (the user just picked no goals) and must not be treated the same
    # as "the client didn't send this field", or every request from a
    # user with no goals would trigger a needless profile re-fetch.
    monthly_income = request.monthly_income
    lifestyle = request.lifestyle
    location_type = request.location_type
    goals = request.goals

    if monthly_income is None or lifestyle is None or location_type is None:
        try:
            profile_resp = supabase.table('user_profiles')\
                .select('*')\
                .eq('id', user["id"])\
                .single()\
                .execute()
            profile = profile_resp.data

            if monthly_income is None:
                monthly_income = profile.get('monthly_income', 0)
            if lifestyle is None:
                lifestyle = profile.get('lifestyle', 'working')
            if location_type is None:
                location_type = profile.get('location_type', 'metro')
            if goals is None:
                goals = profile.get('goals', [])
        except Exception as e:
            print(f"AI budget: profile fetch failed for user {user['id']}: {e}")
            raise HTTPException(
                status_code=400,
                detail="Profile not found. Please complete onboarding first."
            )

    if goals is None:
        goals = []
    
    if not monthly_income or monthly_income <= 0:
        raise HTTPException(
            status_code=400,
            detail="Monthly income required for AI budget suggestion"
        )
    
    # Call AI
    result = ai_assistant.suggest_budget(
        user_id=user["id"],
        monthly_income=monthly_income,
        lifestyle=lifestyle,
        location_type=location_type,
        goals=goals or [],
    )
    
    if not result["success"]:
        print(f"AI budget: suggest_budget failed for user {user['id']}: {result.get('error')}")
        raise HTTPException(
            status_code=400,
            detail=result.get("error", "AI suggestion failed")
        )
    
    return result


@router.delete("/{category}")
def delete_category_budget(
    category: str,
    user: dict = Depends(get_current_user)
):
    """Delete a specific category budget."""
    success = BudgetCoach.delete_budget(user["id"], category)
    if not success:
        raise HTTPException(status_code=400, detail="Failed to delete budget")
    return {"message": f"Deleted {category} budget"}
