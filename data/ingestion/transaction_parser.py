import re
from typing import Optional, Dict, Any
from datetime import datetime
from data_cleaner import clean_merchant, clean_amount

AMOUNT_PATTERN: str = r'(?:₹|rs\.?|inr)\s*(\d+(?:\.\d{1,2})?)'
DATE_PATTERN: str = r'(\d{2}[-/]\d{2}[-/]\d{4}|\d{4}[-/]\d{2}[-/]\d{2})'
MERCHANT_PATTERN: str = r'(?:to|at|for|@)\s+([a-zA-Z][a-zA-Z0-9\s]{1,30}?)(?:\s+(?:via|using|on|through)|$)'
UPI_PATTERN: str = r'(?:upi|neft|imps|rtgs)'


def parse_sms(sms_text: str) -> Dict[str, Any]:
    if not sms_text:
        return {"amount": None, "date": None, "merchant": None, "raw_text": sms_text}

    text_lower = sms_text.lower()

    amount_match = re.search(AMOUNT_PATTERN, text_lower, re.IGNORECASE)
    amount = float(amount_match.group(1)) if amount_match else None

    date_match = re.search(DATE_PATTERN, sms_text)
    date = date_match.group(1) if date_match else None

    merchant_match = re.search(MERCHANT_PATTERN, sms_text, re.IGNORECASE)
    merchant = None
    if merchant_match:
        raw_merchant = merchant_match.group(1).strip()
        merchant = clean_merchant(raw_merchant)

    is_debit = any(word in text_lower for word in ['paid', 'debited', 'sent', 'transferred'])
    is_credit = any(word in text_lower for word in ['received', 'credited', 'added'])
    transaction_type = 'debit' if is_debit else ('credit' if is_credit else 'unknown')

    return {
        "amount": amount,
        "date": date,
        "merchant": merchant,
        "transaction_type": transaction_type,
        "raw_text": sms_text,
        "is_upi": bool(re.search(UPI_PATTERN, text_lower)),
    }


def parse_multiple_sms(messages: list) -> list:
    return [parse_sms(msg) for msg in messages if msg]


if __name__ == "__main__":
    test_messages = [
        "Paid ₹350 to Swiggy via UPI on 21-03-2026",
        "Rs.150 debited from your account for Uber on 22-03-2026",
        "INR 1200 transferred to Amazon on 23-03-2026 via NEFT",
        "Your account credited with ₹5000 on 24-03-2026",
        "₹199 paid to Netflix on 25-03-2026",
    ]
    print("Testing SMS Transaction Parser:")
    print("-" * 60)
    for msg in test_messages:
        result = parse_sms(msg)
        print(f"\n  SMS: {msg[:50]}...")
        print(f"  Amount:   ₹{result['amount']}")
        print(f"  Date:     {result['date']}")
        print(f"  Merchant: {result['merchant']}")
        print(f"  Type:     {result['transaction_type']}")