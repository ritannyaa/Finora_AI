"""
Round-Up Savings Routes
"""

import os
import sys
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel, Field
from typing import Optional

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

from backend.middleware.auth_middleware import get_current_user
from backend.services.roundup_service import RoundUpService

router = APIRouter()


# ============================================
# REQUEST MODELS
# ============================================

_MAX_AMOUNT = 10_000_000


class GoalSettings(BaseModel):
    # Round-up safety settings. All optional; null = no limit / off.
    min_transfer_amount: Optional[float] = Field(default=None, ge=0, le=_MAX_AMOUNT)
    max_monthly_roundup: Optional[float] = Field(default=None, ge=0, le=_MAX_AMOUNT)
    low_balance_threshold: Optional[float] = Field(default=None, ge=0, le=_MAX_AMOUNT)
    reminder_enabled: Optional[bool] = None
    reminder_weekday: Optional[int] = Field(default=None, ge=0, le=6)  # 0 = Monday


class CreateGoalRequest(GoalSettings):
    goal_name: str = Field(min_length=1, max_length=80)
    goal_amount: float = Field(gt=0, le=_MAX_AMOUNT)
    roundup_level: int = 10  # preset 10/50/100 or a custom ₹5–₹1000
    target_date: Optional[str] = None
    icon: str = '🎯'
    savings_upi_id: Optional[str] = None
    savings_upi_name: str = 'My Savings'


class UpdateGoalRequest(GoalSettings):
    goal_name: Optional[str] = Field(default=None, max_length=80)
    goal_amount: Optional[float] = Field(default=None, gt=0, le=_MAX_AMOUNT)
    roundup_level: Optional[int] = None
    icon: Optional[str] = Field(default=None, max_length=40)
    savings_upi_id: Optional[str] = None
    savings_upi_name: Optional[str] = None


_SETTING_KEYS = ('min_transfer_amount', 'max_monthly_roundup', 'low_balance_threshold',
                 'reminder_enabled', 'reminder_weekday')


def _settings_from(request: GoalSettings) -> dict:
    """Only the settings the client actually sent (null clears a limit)."""
    return {k: getattr(request, k) for k in _SETTING_KEYS if k in request.model_fields_set}


class RecordRoundupRequest(BaseModel):
    amount: float
    merchant: Optional[str] = None
    transaction_id: Optional[str] = None
    transaction_date: Optional[str] = None


# ============================================
# ENDPOINTS
# ============================================

@router.get("/summary")
def get_summary(user: dict = Depends(get_current_user)):
    """Get complete savings summary with goal and stats."""
    return RoundUpService.get_summary(user["id"])


@router.post("/goal")
def create_goal(
    request: CreateGoalRequest,
    user: dict = Depends(get_current_user)
):
    """Create or replace savings goal."""
    if request.goal_amount <= 0:
        raise HTTPException(status_code=400, detail="Goal amount must be positive")
    
    if not RoundUpService.is_valid_level(request.roundup_level):
        raise HTTPException(status_code=400, detail=RoundUpService.LEVEL_ERROR)
    settings = _settings_from(request)
    err = RoundUpService.validate_settings({}, settings)
    if err:
        raise HTTPException(status_code=400, detail=err)

    result = RoundUpService.create_goal(
        user_id=user["id"],
        goal_name=request.goal_name,
        goal_amount=request.goal_amount,
        roundup_level=request.roundup_level,
        target_date=request.target_date,
        icon=request.icon,
        savings_upi_id=request.savings_upi_id,
        savings_upi_name=request.savings_upi_name,
        settings=settings,
    )
    
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))
    
    return result


@router.put("/goal")
def update_goal(
    request: UpdateGoalRequest,
    user: dict = Depends(get_current_user)
):
    """Update goal details and round-up settings without resetting progress."""
    if request.roundup_level is not None and not RoundUpService.is_valid_level(request.roundup_level):
        raise HTTPException(status_code=400, detail=RoundUpService.LEVEL_ERROR)
    result = RoundUpService.update_goal_settings(
        user_id=user["id"],
        goal_name=request.goal_name,
        goal_amount=request.goal_amount,
        roundup_level=request.roundup_level,
        icon=request.icon,
        savings_upi_id=request.savings_upi_id,
        savings_upi_name=request.savings_upi_name,
        settings=_settings_from(request),
    )
    
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "Failed to update goal"))
    
    return {"message": "Goal updated", "success": True}


@router.post("/pause")
def pause_roundups(user: dict = Depends(get_current_user)):
    """Stop new round-ups. Spends made while paused are never rounded up."""
    result = RoundUpService.set_paused(user["id"], True)
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))
    return result


@router.post("/resume")
def resume_roundups(user: dict = Depends(get_current_user)):
    """Resume round-ups from today."""
    result = RoundUpService.set_paused(user["id"], False)
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))
    return result


@router.post("/transfer")
def start_transfer(user: dict = Depends(get_current_user)):
    """
    Reserve the waiting round-ups for one UPI transfer. Refused below the
    minimum transfer amount or when it would breach the low-balance limit.
    Returns the already-open transfer if there is one.
    """
    result = RoundUpService.initiate_transfer(user["id"])
    if not result["success"]:
        status = 409 if result.get("code") in ("below_minimum", "low_balance", "nothing_to_transfer") else 400
        raise HTTPException(status_code=status, detail={"code": result.get("code"), "message": result.get("error")})
    return result


@router.post("/transfer/{transfer_id}/confirm")
def confirm_transfer(transfer_id: str, user: dict = Depends(get_current_user)):
    """The user completed the transfer. Safe to call twice."""
    result = RoundUpService.confirm_transfer(user["id"], transfer_id)
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))
    return result


@router.post("/transfer/{transfer_id}/cancel")
def cancel_transfer(transfer_id: str, user: dict = Depends(get_current_user)):
    """The transfer didn't happen; its round-ups go back to pending."""
    result = RoundUpService.cancel_transfer(user["id"], transfer_id)
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))
    return result


@router.get("/transfers")
def list_transfers(limit: int = 20, user: dict = Depends(get_current_user)):
    """Transfer history (pending, confirmed, cancelled)."""
    transfers = RoundUpService.get_transfers(user["id"], limit=min(max(limit, 1), 100))
    return {"transfers": transfers, "count": len(transfers)}


@router.delete("/goal")
def delete_goal(user: dict = Depends(get_current_user)):
    """Archive the active goal. Its round-ups and transfers are kept as history."""
    success = RoundUpService.delete_goal(user["id"])
    if not success:
        raise HTTPException(status_code=400, detail="Failed to delete")
    return {"message": "Goal deleted"}


@router.post("/roundup")
def record_roundup(
    request: RecordRoundupRequest,
    user: dict = Depends(get_current_user)
):
    """Record a manual round-up for a transaction."""
    if request.amount <= 0:
        raise HTTPException(status_code=400, detail="Amount must be positive")
    
    result = RoundUpService.record_roundup(
        user_id=user["id"],
        amount=request.amount,
        merchant=request.merchant,
        transaction_id=request.transaction_id,
        transaction_date=request.transaction_date,
    )
    
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))
    
    return result


@router.post("/sweep")
def sweep_pending(user: dict = Depends(get_current_user)):
    """Legacy one-step confirmation (older app versions): records and confirms a transfer of everything pending."""
    result = RoundUpService.sweep_pending(user["id"])

    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))

    return result


@router.post("/process-all")
def process_all_transactions(user: dict = Depends(get_current_user)):
    """
    Process ALL user transactions and generate round-ups.
    Useful for initial setup or when user creates a new goal.
    """
    result = RoundUpService.process_all_transactions(user["id"])
    
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error"))
    
    return result


@router.get("/history")
def get_history(
    limit: int = 20,
    user: dict = Depends(get_current_user)
):
    """Get recent round-up history."""
    roundups = RoundUpService.get_recent_roundups(user["id"], limit=min(max(limit, 1), 200))
    return {"roundups": roundups, "count": len(roundups)}


@router.get("/calculate/{amount}")
def calculate_roundup(
    amount: float,
    level: int = 10,
    user: dict = Depends(get_current_user)
):
    """Preview what a round-up would be for a given amount and level."""
    if not RoundUpService.is_valid_level(level):
        raise HTTPException(status_code=400, detail=RoundUpService.LEVEL_ERROR)
    
    return RoundUpService.calculate_roundup(amount, level)
