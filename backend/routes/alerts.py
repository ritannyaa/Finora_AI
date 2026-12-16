"""
Financial alerts inbox: unusual spending (anomalies), predicted cash
shortages and proactive insights. Scoped to the signed-in user.
"""

from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from backend.middleware.auth_middleware import get_current_user
from backend.services.financial_anomalies import AlertNotFound, FinancialAlerts
from backend.services.intelligence_common import SchemaMissing

router = APIRouter()


class PreferencesRequest(BaseModel):
    sensitivity: Optional[str] = Field(default=None, pattern='^(low|normal|high)$')
    min_amount: Optional[float] = Field(default=None, ge=0, le=10_000_000)
    muted_types: Optional[List[str]] = Field(default=None, max_length=10)
    muted_categories: Optional[List[str]] = Field(default=None, max_length=20)
    expected_merchants: Optional[List[str]] = Field(default=None, max_length=500)


def _run(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except AlertNotFound:
        raise HTTPException(status_code=404, detail='Alert not found')
    except SchemaMissing as e:
        raise HTTPException(status_code=503, detail=str(e))


@router.get("/", summary="Alerts, newest first")
def list_alerts(
    status: Optional[str] = Query(default='active', pattern='^(active|new|seen|dismissed|expected)$'),
    kind: Optional[str] = Query(default=None, pattern='^(anomaly|cash_flow|goal|insight)$'),
    limit: int = Query(default=50, ge=1, le=200),
    user: dict = Depends(get_current_user),
):
    alerts = _run(FinancialAlerts.list_alerts, user["id"], status, kind, limit)
    return {"alerts": alerts, "count": len(alerts)}


@router.get("/unread-count", summary="Number of new alerts")
def unread_count(user: dict = Depends(get_current_user)):
    return _run(FinancialAlerts.unread_count, user["id"])


@router.post("/scan", summary="Check recent transactions for unusual spending (idempotent)")
def scan(user: dict = Depends(get_current_user)):
    return _run(FinancialAlerts.scan, user["id"])


@router.post("/seen", summary="Mark all new alerts as seen")
def mark_all_seen(user: dict = Depends(get_current_user)):
    return {"updated": _run(FinancialAlerts.mark_all_seen, user["id"])}


@router.get("/preferences", summary="Alert sensitivity and mutes")
def get_preferences(user: dict = Depends(get_current_user)):
    return _run(FinancialAlerts.preferences, user["id"])


@router.put("/preferences", summary="Update alert sensitivity and mutes")
def update_preferences(request: PreferencesRequest, user: dict = Depends(get_current_user)):
    changes = {k: getattr(request, k) for k in request.model_fields_set if getattr(request, k) is not None}
    return _run(FinancialAlerts.update_preferences, user["id"], changes)


@router.post("/{alert_id}/seen", summary="Mark an alert as seen")
def mark_seen(alert_id: str, user: dict = Depends(get_current_user)):
    return _run(FinancialAlerts.set_status, user["id"], alert_id, 'seen')


@router.post("/{alert_id}/dismiss", summary="Dismiss an alert (it will not come back)")
def dismiss(alert_id: str, user: dict = Depends(get_current_user)):
    return _run(FinancialAlerts.set_status, user["id"], alert_id, 'dismissed')


@router.post("/{alert_id}/expected", summary="This was expected — stop flagging this merchant")
def mark_expected(alert_id: str, user: dict = Depends(get_current_user)):
    return _run(FinancialAlerts.set_status, user["id"], alert_id, 'expected')
