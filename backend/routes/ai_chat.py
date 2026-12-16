"""
AI Chat Routes — Unified AI assistant endpoints
"""

import os
import sys
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel
from typing import Optional, Dict, List

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase
from backend.middleware.auth_middleware import get_current_user
from backend.services.ai_service import ai_assistant

router = APIRouter()


class ChatRequest(BaseModel):
    question: str
    include_profile_context: bool = True


class BudgetSuggestionRequest(BaseModel):
    monthly_income: float
    lifestyle: str
    location_type: str
    goals: List[str]


@router.post("/chat")
def chat_with_ai(
    request: ChatRequest,
    user: dict = Depends(get_current_user)
):
    """
    Ask AI assistant any financial question.
    Automatically includes user's profile context.
    """
    context = {}
    
    if request.include_profile_context:
        # Get profile
        profile_resp = supabase.table('user_profiles').select('*').eq('id', user["id"]).single().execute()
        if profile_resp.data:
            context.update({
                'monthly_income': profile_resp.data.get('monthly_income'),
                'lifestyle': profile_resp.data.get('lifestyle'),
            })
    
    result = ai_assistant.chat(
        user_id=user["id"],
        question=request.question,
        context=context
    )
    
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "AI request failed"))
    
    return result


@router.post("/suggest-budget")
def suggest_budget(
    request: BudgetSuggestionRequest,
    user: dict = Depends(get_current_user)
):
    """
    Get AI-suggested budget based on user profile.
    """
    result = ai_assistant.suggest_budget(
        user_id=user["id"],
        monthly_income=request.monthly_income,
        lifestyle=request.lifestyle,
        location_type=request.location_type,
        goals=request.goals,
    )
    
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "AI request failed"))
    
    return result


@router.get("/history")
def get_chat_history(user: dict = Depends(get_current_user), limit: int = 20):
    """
    Get user's recent AI chat history.
    """
    try:
        response = supabase.table('ai_chat_history')\
            .select('*')\
            .eq('user_id', user["id"])\
            .order('created_at', desc=True)\
            .limit(limit)\
            .execute()
        
        return {
            "chats": response.data,
            "count": len(response.data)
        }
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))


@router.get("/quota")
def get_quota(user: dict = Depends(get_current_user)):
    """
    Get user's current AI usage quota.
    """
    try:
        response = supabase.table('ai_usage_quota').select('*').eq('user_id', user["id"]).single().execute()
        
        if not response.data:
            return {
                "requests_today": 0,
                "tokens_today": 0,
                "daily_limit": 50,
                "remaining": 50,
            }
        
        data = response.data
        return {
            "requests_today": data['requests_today'],
            "tokens_today": data['tokens_today'],
            "daily_limit": data['daily_limit'],
            "remaining": data['daily_limit'] - data['requests_today'],
        }
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))
