"""
Financial Goals Planner routes. Every goal and contribution is scoped to
the signed-in user; another user's ids answer 404.
"""

from datetime import date
from typing import Optional

from dateutil.relativedelta import relativedelta
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field, field_validator

from backend.middleware.auth_middleware import get_current_user
from backend.services.goals_planner import GoalError, GoalNotFound, GoalsPlanner
from backend.services.intelligence_common import SchemaMissing

router = APIRouter()

MAX_AMOUNT = 100_000_000  # ₹10 crore, same ceiling as budgets
MAX_YEARS = 30


def _check_deadline(v: Optional[date]) -> Optional[date]:
    if v is None:
        return v
    today = date.today()
    if v <= today:
        raise ValueError('target_date must be in the future')
    if v > today + relativedelta(years=MAX_YEARS):
        raise ValueError(f'target_date must be within {MAX_YEARS} years')
    return v


class CreateGoalRequest(BaseModel):
    name: str = Field(min_length=1, max_length=60)
    icon: str = Field(default='🎯', max_length=8)
    target_amount: float = Field(gt=0, le=MAX_AMOUNT)
    target_date: date
    initial_amount: float = Field(default=0, ge=0, le=MAX_AMOUNT)
    priority: int = Field(default=3, ge=1, le=5)
    linked_roundup_goal_id: Optional[str] = None

    @field_validator('target_date')
    @classmethod
    def _deadline(cls, v):
        return _check_deadline(v)

    @field_validator('name')
    @classmethod
    def _strip(cls, v):
        v = v.strip()
        if not v:
            raise ValueError('name must not be blank')
        return v


class UpdateGoalRequest(BaseModel):
    # Send a field to change it; omit it to leave it unchanged.
    name: Optional[str] = Field(default=None, min_length=1, max_length=60)
    icon: Optional[str] = Field(default=None, max_length=8)
    target_amount: Optional[float] = Field(default=None, gt=0, le=MAX_AMOUNT)
    target_date: Optional[date] = None
    initial_amount: Optional[float] = Field(default=None, ge=0, le=MAX_AMOUNT)
    priority: Optional[int] = Field(default=None, ge=1, le=5)
    status: Optional[str] = Field(default=None, pattern='^(active|paused)$')
    linked_roundup_goal_id: Optional[str] = None

    @field_validator('target_date')
    @classmethod
    def _deadline(cls, v):
        return _check_deadline(v)


class ContributionRequest(BaseModel):
    amount: float = Field(description='Positive to add, negative to withdraw', ge=-MAX_AMOUNT, le=MAX_AMOUNT)
    contributed_on: Optional[date] = None
    note: Optional[str] = Field(default=None, max_length=200)
    client_request_id: Optional[str] = Field(default=None, min_length=8, max_length=64)

    @field_validator('amount')
    @classmethod
    def _non_zero(cls, v):
        if v == 0:
            raise ValueError('amount must not be zero')
        if round(v, 2) != v:
            raise ValueError('amount can have at most 2 decimal places')
        return v


def _run(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except GoalNotFound:
        raise HTTPException(status_code=404, detail='Goal not found')
    except GoalError as e:
        raise HTTPException(status_code=400, detail=str(e))
    except SchemaMissing as e:
        raise HTTPException(status_code=503, detail=str(e))


@router.get("/", summary="All goals with progress")
def list_goals(include_archived: bool = Query(default=False), user: dict = Depends(get_current_user)):
    return _run(GoalsPlanner.list_goals, user["id"], include_archived)


@router.post("/", summary="Create a goal")
def create_goal(request: CreateGoalRequest, user: dict = Depends(get_current_user)):
    return _run(GoalsPlanner.create_goal, user["id"], request.model_dump())


@router.get("/{goal_id}", summary="One goal with progress and contributions")
def get_goal(goal_id: str, user: dict = Depends(get_current_user)):
    return _run(GoalsPlanner.get_goal, user["id"], goal_id)


@router.get("/{goal_id}/plan", summary="Feasibility and suggested adjustments")
def get_plan(goal_id: str, user: dict = Depends(get_current_user)):
    return _run(GoalsPlanner.plan, user["id"], goal_id)


@router.patch("/{goal_id}", summary="Change a goal (e.g. apply a suggestion)")
def update_goal(goal_id: str, request: UpdateGoalRequest, user: dict = Depends(get_current_user)):
    changes = {k: getattr(request, k) for k in request.model_fields_set}
    for k in ('name', 'target_amount', 'target_date', 'priority', 'status', 'initial_amount', 'icon'):
        if k in changes and changes[k] is None:
            raise HTTPException(status_code=422, detail=f'{k} cannot be cleared')
    return _run(GoalsPlanner.update_goal, user["id"], goal_id, changes)


@router.delete("/{goal_id}", summary="Archive a goal (history is kept)")
def archive_goal(goal_id: str, user: dict = Depends(get_current_user)):
    _run(GoalsPlanner.archive_goal, user["id"], goal_id)
    return {"message": "Goal archived"}


@router.post("/{goal_id}/contributions", summary="Log money set aside (or withdrawn)")
def add_contribution(goal_id: str, request: ContributionRequest, user: dict = Depends(get_current_user)):
    if request.contributed_on and request.contributed_on > date.today():
        raise HTTPException(status_code=422, detail='contributed_on cannot be in the future')
    return _run(GoalsPlanner.add_contribution, user["id"], goal_id, request.amount, request.contributed_on,
                request.note, request.client_request_id)


@router.delete("/{goal_id}/contributions/{contribution_id}", summary="Remove a logged contribution")
def delete_contribution(goal_id: str, contribution_id: str, user: dict = Depends(get_current_user)):
    return _run(GoalsPlanner.delete_contribution, user["id"], goal_id, contribution_id)
