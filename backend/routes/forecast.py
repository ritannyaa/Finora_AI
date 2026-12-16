"""
Cash Flow Intelligence routes — forward-looking balance forecast and
shortage warnings. (The point-in-time safe-to-spend view stays at
/budget/cash-flow.)
"""

from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query

from backend.middleware.auth_middleware import get_current_user
from backend.services.cash_flow_forecast import CashFlowForecaster, MAX_HORIZON_DAYS, MIN_HORIZON_DAYS

router = APIRouter()


@router.get("/cash-flow", summary="Day-by-day balance forecast to payday, with shortage prediction")
def get_cash_flow_forecast(
    horizon_days: Optional[int] = Query(default=None, ge=MIN_HORIZON_DAYS, le=MAX_HORIZON_DAYS,
                                        description="Days ahead; default is up to the day before next payday"),
    user: dict = Depends(get_current_user),
):
    try:
        return CashFlowForecaster.get_forecast(user["id"], horizon_days)
    except Exception as e:
        print(f"Forecast failed for {user['id']}: {e}")
        raise HTTPException(status_code=500, detail="Could not build the cash-flow forecast right now.")
