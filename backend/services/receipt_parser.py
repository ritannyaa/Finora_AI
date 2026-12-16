"""
Receipt Parser Service v2 — image scanning uses Gemini Vision, text
parsing stays on Groq.

Groq's free tier no longer includes a vision-capable model on this
account (meta-llama/llama-4-scout-17b-16e-instruct was removed — see
git history), so receipt *images* go to Gemini 2.5 Flash instead, which
is natively multimodal. Everything else in this app (budget suggestions,
chat, insights, the text-only receipt parser below) stays on Groq via
`ai_assistant`.
"""

import os
import sys
import json
import base64
import re
from datetime import date
from typing import Dict, Optional

from google import genai
from google.genai import errors as genai_errors
from google.genai import types

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

from dotenv import load_dotenv
load_dotenv(dotenv_path=os.path.join(PROJECT_ROOT, '.env'))

from backend.services.ai_service import ai_assistant

GEMINI_VISION_MODEL = "gemini-flash-latest"

_gemini_client: Optional["genai.Client"] = None


def _get_gemini_client() -> "genai.Client":
    global _gemini_client
    if _gemini_client is None:
        api_key = os.getenv("GEMINI_API_KEY")
        if not api_key:
            raise ValueError("GEMINI_API_KEY not found in .env file")
        _gemini_client = genai.Client(api_key=api_key)
    return _gemini_client


class ReceiptParser:
    """
    Parse receipts — image in (Gemini Vision), structured data out!
    """

    @staticmethod
    def parse_receipt_image(base64_image: str, user_id: str) -> Dict:
        """
        Send image directly to Gemini. AI extracts everything.
        """
        if not base64_image or len(base64_image) < 100:
            return {'success': False, 'error': 'Invalid image data'}

        try:
            prompt = """Analyze this receipt image and extract data.
Return ONLY valid JSON, no markdown, no explanation.
Format:
{
  "merchant": "Business name",
  "amount": 347.50,
  "date": "2026-07-02",
  "items_count": 3,
  "confidence": "high|medium|low"
}

Rules:
- merchant: Business name from receipt header
- amount: TOTAL amount (float, no currency symbol)
- date: Purchase date in YYYY-MM-DD format
- items_count: Approximate number of items
- confidence: high if clear, low if unclear

If unreadable, return: {"success": false, "error": "reason"}"""

            image_bytes = base64.b64decode(base64_image)
            response = _get_gemini_client().models.generate_content(
                model=GEMINI_VISION_MODEL,
                contents=[
                    prompt,
                    types.Part.from_bytes(data=image_bytes, mime_type="image/jpeg"),
                ],
                config=types.GenerateContentConfig(
                    # Gemini's newer models spend part of max_output_tokens
                    # on internal "thinking" tokens before writing the
                    # actual answer — 300 was low enough that the whole
                    # budget went to thinking and the response came back
                    # empty (finish_reason=MAX_TOKENS). Disabling thinking
                    # (unnecessary for a simple extraction task) and
                    # raising the budget fixes that.
                    thinking_config=types.ThinkingConfig(thinking_budget=0),
                    max_output_tokens=1024,
                    temperature=0.1,
                    # Forces a strict JSON body (no markdown fences, no
                    # conversational preamble) — Gemini otherwise sometimes
                    # wraps the answer in commentary despite the prompt
                    # asking for none, which broke the old naive
                    # ```-prefix-only markdown stripping below.
                    response_mime_type="application/json",
                ),
            )

            content = (response.text or "").strip()
            tokens = (
                response.usage_metadata.total_token_count
                if response.usage_metadata else 0
            )

            parsed = ai_assistant._parse_llm_json(content)
            
            # Track tokens
            ai_assistant._update_quota(user_id, tokens)
            
            if parsed.get('success') is False:
                return parsed
            
            merchant = parsed.get('merchant', 'Unknown Merchant')
            amount = float(parsed.get('amount', 0))
            parsed_date = parsed.get('date', date.today().isoformat())
            
            # Validate date
            try:
                from datetime import datetime
                datetime.strptime(parsed_date, '%Y-%m-%d')
            except (ValueError, TypeError):
                parsed_date = date.today().isoformat()
            
            if amount <= 0:
                return {'success': False, 'error': 'Could not extract amount'}
            
            return {
                'success': True,
                'merchant': merchant.strip(),
                'amount': round(amount, 2),
                'date': parsed_date,
                'items_count': int(parsed.get('items_count', 1)),
                'confidence': parsed.get('confidence', 'medium'),
                'tokens_used': tokens,
            }
        except json.JSONDecodeError:
            return {'success': False, 'error': 'AI returned invalid JSON'}
        except genai_errors.APIError as e:
            if e.code == 429:
                return {
                    'success': False,
                    'error': "AI is busy right now — you've hit today's free usage "
                             "limit for receipt scanning. Please try again later.",
                }
            return {'success': False, 'error': 'AI service error. Please try again.'}
        except Exception as e:
            return {'success': False, 'error': f'Parse error: {str(e)}'}

    @staticmethod
    def parse_receipt_text(raw_text: str, user_id: str) -> Dict:
        """
        Legacy text-only parser (fallback if user provides text).
        """
        if not raw_text or len(raw_text.strip()) < 5:
            return {'success': False, 'error': 'Text too short'}

        if len(raw_text) > 2000:
            raw_text = raw_text[:2000]

        system_prompt = """You are a receipt parser. Extract data from OCR text.
Return ONLY valid JSON:
{
  "merchant": "Business name",
  "amount": 347.50,
  "date": "2026-07-02",
  "items_count": 3,
  "confidence": "high|medium|low"
}"""

        user_prompt = f"Parse this receipt:\n\n{raw_text}\n\nReturn JSON only."

        result = ai_assistant._call_llm(system_prompt, user_prompt, max_tokens=300)
        if not result["success"]:
            return {'success': False, 'error': result.get('error', 'AI failed')}

        content = result["content"].strip()
        if content.startswith("```"):
            content = content.split("```")[1]
            if content.startswith("json"):
                content = content[4:]
        content = content.strip()

        try:
            parsed = json.loads(content)
            ai_assistant._update_quota(user_id, result["tokens"])
            
            if parsed.get('success') is False:
                return parsed
            
            amount = float(parsed.get('amount', 0))
            if amount <= 0:
                return {'success': False, 'error': 'Invalid amount'}
            
            return {
                'success': True,
                'merchant': parsed.get('merchant', 'Unknown').strip(),
                'amount': round(amount, 2),
                'date': parsed.get('date', date.today().isoformat()),
                'items_count': int(parsed.get('items_count', 1)),
                'confidence': parsed.get('confidence', 'medium'),
                'tokens_used': result["tokens"],
            }
        except Exception as e:
            return {'success': False, 'error': str(e)}
