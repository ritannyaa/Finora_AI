"""
Subscription Killer Routes
"""

import os
import sys
import json
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel
from typing import Optional

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase
from backend.middleware.auth_middleware import get_current_user
from backend.services.subscription_killer import SubscriptionKiller
from backend.services.ai_service import ai_assistant

router = APIRouter()


class CancelRequest(BaseModel):
    subscription_id: str


class RestoreRequest(BaseModel):
    subscription_id: str


class FCMTokenRequest(BaseModel):
    fcm_token: str
    device_type: str  # 'ios' or 'android'


@router.post("/detect")
def detect_subscriptions(user: dict = Depends(get_current_user)):
    """
    Detect subscriptions from user's transaction history.
    Saves detected ones to database.
    """
    # Always save — even an empty result — so stale rows that no longer
    # qualify get pruned (user-confirmed and dismissed rows are kept).
    result = SubscriptionKiller.refresh(user["id"])
    if not result.get("success"):
        raise HTTPException(status_code=500, detail=result.get("error", "Detection failed"))
    detected = [{k: v for k, v in d.items() if k != 'suspicious_txn'} for d in result.get("detected", [])]

    if not detected:
        return {
            "message": "No subscriptions detected yet. Add more transactions first.",
            "count": 0,
            "subscriptions": []
        }

    
    return {
        "message": f"Detected {result.get('saved', 0)} subscriptions",
        "count": result.get('saved', 0),
        "subscriptions": detected,
    }


@router.get("/list")
def list_subscriptions(
    include_cancelled: bool = False,
    include_dismissed: bool = False,
    user: dict = Depends(get_current_user)
):
    """Get all user's subscriptions, each with monthly_amount and alerts[]."""
    subs = SubscriptionKiller.get_user_subscriptions(
        user["id"], include_cancelled=include_cancelled, include_dismissed=include_dismissed,
    )
    return {
        "subscriptions": subs,
        "count": len(subs)
    }


@router.get("/savings")
def get_savings(user: dict = Depends(get_current_user)):
    """Get savings summary."""
    return SubscriptionKiller.calculate_savings(user["id"])


@router.post("/{subscription_id}/confirm")
def confirm_subscription(subscription_id: str, user: dict = Depends(get_current_user)):
    """User confirms a detection is a real subscription / bill."""
    if not SubscriptionKiller.confirm(user["id"], subscription_id):
        raise HTTPException(status_code=404, detail="Subscription not found")
    return {"message": "Subscription confirmed"}


@router.post("/{subscription_id}/dismiss")
def dismiss_subscription(subscription_id: str, user: dict = Depends(get_current_user)):
    """User says this is not a subscription. It is remembered and never re-detected."""
    if not SubscriptionKiller.dismiss(user["id"], subscription_id):
        raise HTTPException(status_code=404, detail="Subscription not found")
    return {"message": "Marked as not a subscription"}


@router.post("/{subscription_id}/cancel")
def cancel_subscription(
    subscription_id: str,
    user: dict = Depends(get_current_user)
):
    """Mark a subscription as cancelled."""
    success = SubscriptionKiller.mark_cancelled(user["id"], subscription_id)
    if not success:
        raise HTTPException(status_code=400, detail="Failed to cancel")
    return {"message": "Subscription cancelled"}


@router.post("/{subscription_id}/restore")
def restore_subscription(
    subscription_id: str,
    user: dict = Depends(get_current_user)
):
    """Restore a cancelled subscription."""
    success = SubscriptionKiller.unmark_cancelled(user["id"], subscription_id)
    if not success:
        raise HTTPException(status_code=400, detail="Failed to restore")
    return {"message": "Subscription restored"}


@router.post("/{subscription_id}/ai-verdict")
def get_ai_verdict(
    subscription_id: str,
    user: dict = Depends(get_current_user)
):
    """Get AI verdict on whether to keep/review/cancel."""
    try:
        # Get subscription details
        sub_resp = supabase.table('subscriptions')\
            .select('*')\
            .eq('id', subscription_id)\
            .eq('user_id', user["id"])\
            .single().execute()
        
        sub = sub_resp.data
        if not sub:
            raise HTTPException(status_code=404, detail="Subscription not found")
        
        # Build prompt
        system_prompt = """You are a smart financial advisor.
Analyze subscriptions and give a verdict in JSON format only.
Verdicts: keep | review | cancel
Be direct, friendly, and explain your reasoning briefly (1-2 sentences)."""
        
        user_prompt = f"""Analyze this subscription:
- Merchant: {sub['merchant']}
- Amount: Rs.{sub['estimated_amount']}/{sub['interval_type']}
- Times paid: {sub['occurrences']}
- First seen: {sub.get('first_seen', 'unknown')}
- Last seen: {sub.get('last_seen', 'unknown')}

Respond with ONLY this JSON (no markdown):
{{
  "verdict": "keep" or "review" or "cancel",
  "reasoning": "1-2 sentence explanation"
}}"""
        
        result = ai_assistant._call_groq(
            system_prompt, user_prompt, max_tokens=200
        )
        
        if not result["success"]:
            raise HTTPException(status_code=400, detail=result.get("error"))
        
        # Parse response
        content = result["content"].strip()
        if content.startswith("```"):
            content = content.split("```")[1]
            if content.startswith("json"):
                content = content[4:]
        verdict_data = json.loads(content.strip())
        
        # Update subscription with AI verdict
        supabase.table('subscriptions').update({
            'ai_verdict': verdict_data['verdict'],
            'ai_reasoning': verdict_data['reasoning'],
        }).eq('id', subscription_id).eq('user_id', user["id"]).execute()
        
        # Track tokens
        ai_assistant._update_quota(user["id"], result["tokens"])
        
        return {
            "success": True,
            "verdict": verdict_data['verdict'],
            "reasoning": verdict_data['reasoning'],
            "tokens_used": result["tokens"],
        }
    except json.JSONDecodeError:
        raise HTTPException(status_code=500, detail="AI returned invalid response")
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))


# ============================================
# FCM TOKEN MANAGEMENT
# ============================================

@router.post("/fcm/register")
def register_fcm_token(
    request: FCMTokenRequest,
    user: dict = Depends(get_current_user)
):
    """
    Register a Firebase Cloud Messaging token for this device.
    Used to send push notifications.
    """
    try:
        supabase.table('fcm_tokens').upsert({
            'user_id': user["id"],
            'fcm_token': request.fcm_token,
            'device_type': request.device_type,
        }, on_conflict='user_id,fcm_token').execute()
        
        return {"message": "FCM token registered"}
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))
