"""
Receipt Scanner Routes v2 - Uses Groq Vision (image directly)
"""

import os
import sys
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel
from typing import Optional
from datetime import date, datetime

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase
from backend.middleware.auth_middleware import get_current_user
from backend.services.receipt_parser import ReceiptParser
from backend.services.roundup_service import RoundUpService

router = APIRouter()


class ParseImageRequest(BaseModel):
    base64_image: str  # Image as base64 string


class ParseTextRequest(BaseModel):
    raw_text: str


class SaveReceiptRequest(BaseModel):
    merchant: str
    amount: float
    date: str
    trigger_roundup: bool = True


@router.post("/parse-image")
def parse_receipt_image(
    request: ParseImageRequest,
    user: dict = Depends(get_current_user)
):
    """
    Parse receipt image using Groq Vision AI.
    Send image as base64, get structured data back.
    """
    if not request.base64_image or len(request.base64_image) < 100:
        raise HTTPException(status_code=400, detail="Invalid image data")
    
    result = ReceiptParser.parse_receipt_image(
        base64_image=request.base64_image,
        user_id=user["id"],
    )
    
    if not result.get("success"):
        raise HTTPException(
            status_code=400,
            detail=result.get("error", "Parse failed")
        )
    
    return result


@router.post("/parse")
def parse_receipt_text(
    request: ParseTextRequest,
    user: dict = Depends(get_current_user)
):
    """Legacy text-only parser."""
    if not request.raw_text or len(request.raw_text.strip()) < 5:
        raise HTTPException(status_code=400, detail="Text too short")
    
    result = ReceiptParser.parse_receipt_text(
        raw_text=request.raw_text,
        user_id=user["id"],
    )
    
    if not result.get("success"):
        raise HTTPException(
            status_code=400,
            detail=result.get("error", "Parse failed")
        )
    
    return result


@router.post("/save")
def save_receipt(
    request: SaveReceiptRequest,
    user: dict = Depends(get_current_user)
):
    """Save receipt as transaction + trigger round-up."""
    if request.amount <= 0:
        raise HTTPException(status_code=400, detail="Amount must be positive")
    
    try:
        fingerprint = f"receipt-{user['id']}-{datetime.now().timestamp()}"
        
        tx_response = supabase.table('raw_transactions').insert({
            'user_id': user["id"],
            'raw_text': request.merchant.lower().strip(),
            'amount': request.amount,
            'transaction_date': request.date,
            'source': 'receipt_scan',
            'processed': True,
            'fingerprint': fingerprint,
        }).execute()
        
        transaction_id = tx_response.data[0]['id'] if tx_response.data else None
        
        roundup_result = None
        if request.trigger_roundup and transaction_id:
            roundup_result = RoundUpService.record_roundup(
                user_id=user["id"],
                amount=request.amount,
                merchant=request.merchant,
                transaction_id=transaction_id,
                transaction_date=request.date,
            )
        
        return {
            "success": True,
            "transaction_id": transaction_id,
            "message": f"Saved: {request.merchant} ₹{request.amount}",
            "roundup": roundup_result,
        }
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))
