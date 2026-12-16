"""
Auth Middleware — Protect routes that require authentication.
Adds user_id to request state so routes can access it.
"""

import os
import sys
from fastapi import Request, HTTPException, Depends
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

from backend.services.auth_service import verify_token

security = HTTPBearer()


async def get_current_user(credentials: HTTPAuthorizationCredentials = Depends(security)) -> dict:
    """
    FastAPI dependency to protect routes.
    
    Usage in routes:
        @router.get("/protected")
        def my_route(user: dict = Depends(get_current_user)):
            user_id = user["id"]
            ...
    """
    if not credentials:
        raise HTTPException(
            status_code=401,
            detail="No authorization token provided"
        )
    
    token = credentials.credentials
    user = verify_token(token)
    
    if not user:
        raise HTTPException(
            status_code=401,
            detail="Invalid or expired token"
        )
    
    return user


async def get_current_user_optional(request: Request) -> dict:
    """
    Optional auth — allows both logged in and anonymous users.
    Returns None if no token, user dict if valid token.
    """
    auth_header = request.headers.get("Authorization")
    if not auth_header:
        return None
    
    token = auth_header.replace("Bearer ", "")
    return verify_token(token)
