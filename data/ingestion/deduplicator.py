import hashlib
from typing import Optional
from db_client import supabase


def generate_fingerprint(merchant: str, amount: float, date: str) -> str:
    raw_string = f"{merchant.lower().strip()}{float(amount)}{date.strip()}"
    fingerprint = hashlib.sha512(raw_string.encode('utf-8')).hexdigest()
    return fingerprint


def is_duplicate(fingerprint: str, user_id: Optional[str] = None) -> bool:
    try:
        query = supabase.table('raw_transactions') \
            .select('id') \
            .eq('fingerprint', fingerprint)
        if user_id:
            query = query.eq('user_id', user_id)
        response = query.execute()
        return len(response.data) > 0
    except Exception as e:
        print(f"⚠️  Duplicate check failed: {e}")
        return False


def get_duplicate_count() -> int:
    try:
        response = supabase.table('raw_transactions') \
            .select('id') \
            .not_.is_('fingerprint', 'null') \
            .execute()
        return len(response.data)
    except Exception as e:
        print(f"⚠️  Count check failed: {e}")
        return 0


if __name__ == "__main__":
    print("Testing Deduplicator:")
    print("-" * 40)

    fp1 = generate_fingerprint("swiggy", 350.0, "2026-03-10")
    fp2 = generate_fingerprint("swiggy", 350.0, "2026-03-10")
    fp3 = generate_fingerprint("uber", 150.0, "2026-03-11")

    print(f"  Fingerprint 1: {fp1[:30]}...")
    print(f"  Fingerprint 2: {fp2[:30]}...")
    print(f"  Same transaction same fingerprint: {fp1 == fp2}")
    print(f"  Different transaction different fingerprint: {fp1 != fp3}")
    print(f"  Is duplicate in DB: {is_duplicate(fp1)}")
    print(f"  Total records with fingerprint: {get_duplicate_count()}")