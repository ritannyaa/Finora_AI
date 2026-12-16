"""
Finora AI Financial Agent routes: proactive insights and the what-if
simulator. Simulations are read-only — they never change transactions,
balances, budgets, goals or savings.
"""

from datetime import date as Date
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from backend.middleware.auth_middleware import get_current_user
from backend.services.financial_agent import FinancialAgent
from backend.services.intelligence_common import SchemaMissing

router = APIRouter()


class SimulateRequest(BaseModel):
    type: str = Field(pattern='^(one_time_purchase|recurring_spend|increase_savings)$')
    amount: float = Field(gt=0, le=100_000_000)
    date: Optional[Date] = Field(default=None, description='Purchase date (one-time purchases)')
    label: Optional[str] = Field(default=None, max_length=40)
    goal_id: Optional[str] = Field(default=None, description='Goal to direct extra savings to')


class AskRequest(BaseModel):
    question: str = Field(min_length=3, max_length=500)


@router.get("/insights", summary="Proactive, personalised insights")
def get_insights(narrate: bool = Query(default=True, description="Let the AI reword insights"),
                 user: dict = Depends(get_current_user)):
    try:
        return FinancialAgent.insights(user["id"], narrate_with_ai=narrate)
    except SchemaMissing as e:
        raise HTTPException(status_code=503, detail=str(e))
    except Exception as e:
        print(f"Insights failed for {user['id']}: {e}")
        raise HTTPException(status_code=500, detail="Could not generate insights right now.")


@router.post("/simulate", summary="What-if simulation (hypothetical, nothing is saved)")
def simulate(request: SimulateRequest, user: dict = Depends(get_current_user)):
    if request.date and request.date < Date.today():
        raise HTTPException(status_code=422, detail='date cannot be in the past')
    try:
        return FinancialAgent.simulate(user["id"], request.model_dump())
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))


@router.post("/ask", summary="Ask a what-if question in plain words")
def ask(request: AskRequest, user: dict = Depends(get_current_user)):
    try:
        return FinancialAgent.ask(user["id"], request.question.strip())
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
