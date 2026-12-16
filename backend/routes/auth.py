"""
Auth Routes — Signup, Login, Profile management
"""

import os
import sys
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel, EmailStr
from typing import Optional, List

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase
from backend.middleware.auth_middleware import get_current_user
from backend.services.auth_service import get_user_profile, update_user_profile, delete_user_account

router = APIRouter()


# ============================================
# REQUEST/RESPONSE MODELS
# ============================================

class SignupRequest(BaseModel):
    email: EmailStr
    password: str
    full_name: str


class LoginRequest(BaseModel):
    email: EmailStr
    password: str


class OnboardingRequest(BaseModel):
    monthly_income: float
    lifestyle: str  # 'student' | 'working' | 'family' | 'retired'
    location_type: str  # 'metro' | 'tier2' | 'town' | 'village'
    goals: List[str]  # ['emergency', 'gadget', 'travel', 'debt', 'investment']


class ProfileUpdateRequest(BaseModel):
    full_name: Optional[str] = None
    monthly_income: Optional[float] = None
    lifestyle: Optional[str] = None
    location_type: Optional[str] = None
    goals: Optional[List[str]] = None


# ============================================
# AUTH ENDPOINTS
# ============================================

@router.post("/signup")
def signup(request: SignupRequest):
    """
    Sign up new user with email + password.
    Auto-creates user_profiles row via trigger.
    """
    try:
        response = supabase.auth.sign_up({
            "email": request.email,
            "password": request.password,
            "options": {
                "data": {
                    "full_name": request.full_name
                }
            }
        })
        
        if response.user is None:
            raise HTTPException(status_code=400, detail="Signup failed")
        
        return {
            "message": "Signup successful! Please check your email for verification.",
            "user": {
                "id": response.user.id,
                "email": response.user.email,
                "full_name": request.full_name,
            },
            "session": {
                "access_token": response.session.access_token if response.session else None,
                "refresh_token": response.session.refresh_token if response.session else None,
            } if response.session else None
        }
    except Exception as e:
        error_msg = str(e)
        if "already registered" in error_msg.lower():
            raise HTTPException(status_code=400, detail="Email already registered. Please login.")
        raise HTTPException(status_code=400, detail=f"Signup error: {error_msg}")


@router.post("/login")
def login(request: LoginRequest):
    """
    Login with email + password.
    Returns JWT token to be used in subsequent requests.
    """
    try:
        response = supabase.auth.sign_in_with_password({
            "email": request.email,
            "password": request.password,
        })
        
        if response.user is None or response.session is None:
            raise HTTPException(status_code=401, detail="Invalid credentials")
        
        return {
            "message": "Login successful",
            "user": {
                "id": response.user.id,
                "email": response.user.email,
            },
            "session": {
                "access_token": response.session.access_token,
                "refresh_token": response.session.refresh_token,
                "expires_at": response.session.expires_at,
            }
        }
    except HTTPException:
        raise
    except Exception as e:
        error_msg = str(e)
        if "invalid" in error_msg.lower() or "credentials" in error_msg.lower():
            raise HTTPException(status_code=401, detail="Invalid email or password")
        raise HTTPException(status_code=400, detail=f"Login error: {error_msg}")


@router.post("/logout")
def logout(user: dict = Depends(get_current_user)):
    """
    Logout current user (invalidate their session).
    """
    try:
        supabase.auth.sign_out()
        return {"message": "Logged out successfully"}
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"Logout error: {e}")


# ============================================
# PROFILE ENDPOINTS
# ============================================

@router.get("/profile")
def get_profile(user: dict = Depends(get_current_user)):
    """
    Get current user's profile.
    """
    profile = get_user_profile(user["id"])
    if not profile:
        raise HTTPException(status_code=404, detail="Profile not found")
    
    return {
        "user": user,
        "profile": profile
    }


@router.post("/onboarding")
def complete_onboarding(
    request: OnboardingRequest,
    user: dict = Depends(get_current_user)
):
    """
    Complete user onboarding with financial info.
    """
    updates = {
        "monthly_income": request.monthly_income,
        "lifestyle": request.lifestyle,
        "location_type": request.location_type,
        "goals": request.goals,
        "onboarding_completed": True,
    }
    
    updated = update_user_profile(user["id"], updates)
    
    if not updated:
        raise HTTPException(status_code=400, detail="Failed to update profile")
    
    return {
        "message": "Onboarding completed successfully!",
        "profile": updated
    }


@router.put("/profile")
def update_profile(
    request: ProfileUpdateRequest,
    user: dict = Depends(get_current_user)
):
    """
    Update profile fields.
    """
    # Only include fields that are provided
    updates = {k: v for k, v in request.dict().items() if v is not None}
    
    if not updates:
        raise HTTPException(status_code=400, detail="No fields to update")
    
    updated = update_user_profile(user["id"], updates)
    
    if not updated:
        raise HTTPException(status_code=400, detail="Failed to update profile")
    
    return {
        "message": "Profile updated",
        "profile": updated
    }


@router.get("/me")
def get_me(user: dict = Depends(get_current_user)):
    """
    Quick endpoint to check if user is logged in.
    Used by frontend to verify token on app startup.
    """
    return {"user": user, "authenticated": True}


@router.delete("/account")
def delete_account(user: dict = Depends(get_current_user)):
    """
    Permanently erase the current user's account and all their data
    (transactions, budgets, subscriptions, savings goals, etc.) across
    every table, then delete the Supabase Auth user itself. Cannot be
    undone.
    """
    try:
        delete_user_account(user["id"])
        return {"message": "Account and all associated data permanently deleted"}
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"Account deletion failed: {e}")
