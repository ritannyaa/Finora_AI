"""
Patch script for backend/routes/transactions.py:
1. Add user_id filter to GET / (security fix)
2. Add auth Depends
3. Add new GET /monthly-summary endpoint

Run from: cd ~/ai-financial-intelligence-assistant/
"""
from pathlib import Path

p = Path("backend/routes/transactions.py")
s = p.read_text()

# --- 1. Add auth imports if missing ---
if "from backend.middleware.auth_middleware import get_current_user" not in s:
    s = s.replace(
        "from fastapi import APIRouter, HTTPException, Query",
        "from fastapi import APIRouter, HTTPException, Query, Depends\n"
        "from backend.middleware.auth_middleware import get_current_user",
    )
    print("OK: imports added")

# --- 2. Patch GET / to filter by user_id ---
old_get_all = '''@router.get("/", summary="Get all transactions")
def get_all_transactions(
    limit: int = Query(default=100, le=500, description="Max number of transactions"),
    source: Optional[str] = Query(default=None, description="Filter by source: csv, sms, api"),
    processed: Optional[bool] = Query(default=None, description="Filter by processed status"),
):
    try:
        query = supabase.table('raw_transactions').select('*')
        if source:
            query = query.eq('source', source)
        if processed is not None:
            query = query.eq('processed', processed)
        query = query.order('timestamp', desc=True).limit(limit)
        response = query.execute()
        return {
            "transactions": response.data,
            "count": len(response.data),
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))'''

new_get_all = '''@router.get("/", summary="Get all transactions")
def get_all_transactions(
    limit: int = Query(default=100, le=500, description="Max number of transactions"),
    source: Optional[str] = Query(default=None, description="Filter by source: csv, sms, api"),
    processed: Optional[bool] = Query(default=None, description="Filter by processed status"),
    user: dict = Depends(get_current_user),
):
    try:
        query = (
            supabase.table('raw_transactions')
            .select('*')
            .eq('user_id', user["id"])
        )
        if source:
            query = query.eq('source', source)
        if processed is not None:
            query = query.eq('processed', processed)
        query = query.order('timestamp', desc=True).limit(limit)
        response = query.execute()
        return {
            "transactions": response.data,
            "count": len(response.data),
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))'''

if old_get_all in s:
    s = s.replace(old_get_all, new_get_all)
    print("OK: GET / now filters by user_id (security fix)")
else:
    print("SKIP: GET / didn't match exactly, may already be patched")

# --- 3. Add /monthly-summary endpoint at the end ---
if "monthly-summary" not in s:
    new_endpoint = '''

@router.get("/monthly-summary", summary="Get current month spending summary")
def get_monthly_summary(user: dict = Depends(get_current_user)):
    """
    Returns aggregated spending data for the current month.
    Used by the Home tab hero card.
    """
    from datetime import date
    try:
        today = date.today()
        first_of_month = today.replace(day=1).isoformat()

        # Fetch this month's transactions with amount data
        response = (
            supabase.table('raw_transactions')
            .select('id, raw_text, amount, category, transaction_date')
            .eq('user_id', user["id"])
            .gte('transaction_date', first_of_month)
            .execute()
        )
        txs = response.data or []

        # Aggregate
        total_spent = sum((t.get('amount') or 0) for t in txs)
        transaction_count = len(txs)

        # Category breakdown
        by_category: dict[str, float] = {}
        for t in txs:
            cat = (t.get('category') or 'other').lower()
            by_category[cat] = by_category.get(cat, 0) + (t.get('amount') or 0)

        # Top merchant (by total amount)
        by_merchant: dict[str, float] = {}
        for t in txs:
            m = (t.get('raw_text') or 'Unknown').strip()
            if not m:
                continue
            by_merchant[m] = by_merchant.get(m, 0) + (t.get('amount') or 0)
        top_merchant = None
        if by_merchant:
            name, amt = max(by_merchant.items(), key=lambda kv: kv[1])
            top_merchant = {
                "name": name[0].upper() + name[1:] if name else "",
                "amount": round(amt, 2),
            }

        # Daily average
        day_of_month = today.day
        daily_avg = total_spent / day_of_month if day_of_month > 0 else 0

        return {
            "month": today.month,
            "year": today.year,
            "month_name": today.strftime("%B"),
            "total_spent": round(total_spent, 2),
            "transaction_count": transaction_count,
            "daily_average": round(daily_avg, 2),
            "top_merchant": top_merchant,
            "by_category": {k: round(v, 2) for k, v in by_category.items()},
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))
'''
    s = s.rstrip() + new_endpoint + "\n"
    print("OK: /monthly-summary endpoint added")
else:
    print("SKIP: monthly-summary already exists")

p.write_text(s)
print("Done.")
