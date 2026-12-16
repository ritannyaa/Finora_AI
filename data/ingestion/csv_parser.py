import csv
import os
from typing import List, Dict, Any, Optional
from datetime import datetime
from db_client import supabase
from deduplicator import generate_fingerprint, is_duplicate
from merchant_intelligence import match_merchant
from data_cleaner import clean_merchant, clean_amount


def clean_row(row: Dict[str, str]) -> Optional[Dict[str, Any]]:
    try:
        raw_description = row.get('description', '').strip()
        raw_amount = row.get('amount', '0').strip()
        raw_date = row.get('date', '').strip()

        if not raw_description or not raw_date:
            return None

        description = clean_merchant(raw_description)
        matched_merchant = match_merchant(raw_description)

        try:
            amount = float(raw_amount.replace(',', '').replace('₹', '').strip())
        except ValueError:
            amount = clean_amount(raw_amount)

        fingerprint = generate_fingerprint(description, amount, raw_date)

        return {
            "date": raw_date,
            "description": description,
            "matched_merchant": matched_merchant,
            "amount": amount,
            "fingerprint": fingerprint,
            "raw_description": raw_description,
        }
    except Exception as e:
        print(f"⚠️  Error cleaning row: {e} | Row: {row}")
        return None


def parse_csv(file_path: str) -> List[Dict[str, Any]]:
    if not os.path.exists(file_path):
        raise FileNotFoundError(f"CSV file not found: {file_path}")

    transactions = []
    skipped = 0

    with open(file_path, 'r', encoding='utf-8-sig') as file:
        reader = csv.DictReader(file)
        for row in reader:
            cleaned = clean_row(row)
            if cleaned:
                transactions.append(cleaned)
            else:
                skipped += 1

    if skipped > 0:
        print(f"⚠️  Skipped {skipped} invalid rows")

    return transactions


def display_transactions(transactions: List[Dict[str, Any]]) -> None:
    print(f"\n{'='*65}")
    print(f"  Total Transactions: {len(transactions)}")
    print(f"{'='*65}")
    print(f"  {'Date':<12} {'Merchant':<15} {'Category':<12} {'Amount':>10}")
    print(f"  {'-'*12} {'-'*15} {'-'*12} {'-'*10}")
    for t in transactions:
        print(f"  {t['date']:<12} {t['matched_merchant']:<15} {t.get('description',''):<12} ₹{t['amount']:>9.2f}")
    print(f"{'='*65}\n")


def save_transaction(transaction: Dict[str, Any]) -> bool:
    try:
        fingerprint = transaction.get('fingerprint')
        if not fingerprint:
            fingerprint = generate_fingerprint(
                transaction['description'],
                transaction['amount'],
                transaction['date']
            )

        if is_duplicate(fingerprint):
            return False

        supabase.table('raw_transactions').insert({
            "raw_text": transaction['matched_merchant'],
            "source": "csv",
            "processed": False,
            "fingerprint": fingerprint,
        }).execute()

        return True

    except Exception as e:
        print(f"❌ Failed to save transaction: {e}")
        return False


def save_all_transactions(transactions: List[Dict[str, Any]]) -> Dict[str, int]:
    saved = 0
    skipped = 0
    failed = 0

    for transaction in transactions:
        result = save_transaction(transaction)
        if result is True:
            saved += 1
        elif result is False:
            skipped += 1
        else:
            failed += 1

    return {"saved": saved, "skipped": skipped, "failed": failed}


if __name__ == "__main__":
    file_path = "data/raw/test_transactions.csv"

    print("📂 Parsing CSV file...")
    transactions = parse_csv(file_path)

    display_transactions(transactions)

    print("💾 Saving to Supabase...")
    results = save_all_transactions(transactions)

    print(f"\n📊 Save Results:")
    print(f"   ✅ Saved:   {results['saved']}")
    print(f"   ⏭️  Skipped: {results['skipped']} (duplicates)")
    print(f"   ❌ Failed:  {results['failed']}")
    print(f"\n✅ Done!")