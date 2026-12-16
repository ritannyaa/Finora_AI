"""
Import Routes — turn a CSV/PDF bank statement or a single bank/UPI SMS into
transactions. All parsing lives in FileImportService / backend/pipelines.
"""

import os
import sys
from datetime import datetime
from typing import Optional

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

from fastapi import APIRouter, HTTPException, Depends, UploadFile, File
from pydantic import BaseModel

from backend.middleware.auth_middleware import get_current_user
from backend.services.file_import_service import FileImportService

router = APIRouter()

MAX_CSV_BYTES = 5 * 1024 * 1024   # 5MB
MAX_PDF_BYTES = 10 * 1024 * 1024  # 10MB


class ParseSmsRequest(BaseModel):
    text: str
    # When the SMS arrived (ISO 8601). Used as the transaction date only if
    # the message itself has no date.
    received_at: Optional[str] = None


def _parse_received_at(value: Optional[str]) -> Optional[datetime]:
    if not value:
        return None
    try:
        dt = datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError:
        return None
    if dt.tzinfo is not None:
        dt = dt.astimezone().replace(tzinfo=None)
    return dt


@router.post("/csv", summary="Import transactions from a CSV bank statement")
async def import_csv(
    file: UploadFile = File(...),
    user: dict = Depends(get_current_user),
):
    if not (file.filename or '').lower().endswith('.csv'):
        raise HTTPException(status_code=400, detail="Please upload a .csv file")

    content = await file.read()
    if len(content) > MAX_CSV_BYTES:
        raise HTTPException(status_code=400, detail="File too large (max 5MB)")

    result = FileImportService.parse_csv(content, user["id"])
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "Import failed"))
    return result


@router.post("/pdf", summary="Import transactions from a PDF bank statement")
async def import_pdf(
    file: UploadFile = File(...),
    user: dict = Depends(get_current_user),
):
    if not (file.filename or '').lower().endswith('.pdf'):
        raise HTTPException(status_code=400, detail="Please upload a .pdf file")

    content = await file.read()
    if len(content) > MAX_PDF_BYTES:
        raise HTTPException(status_code=400, detail="File too large (max 10MB)")

    result = FileImportService.parse_pdf(content, user["id"])
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "Import failed"))
    return result


@router.post("/sms", summary="Import a transaction from a bank/UPI SMS alert")
async def import_sms(
    request: ParseSmsRequest,
    user: dict = Depends(get_current_user),
):
    if not request.text or len(request.text.strip()) < 5:
        raise HTTPException(status_code=400, detail="Message too short")

    result = FileImportService.parse_sms(
        request.text, user["id"], received_at=_parse_received_at(request.received_at),
    )
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result.get("error", "Import failed"))
    return result
