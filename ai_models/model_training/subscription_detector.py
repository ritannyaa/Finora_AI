from typing import List, Dict, Any
from collections import defaultdict
from datetime import datetime, timedelta
import sys
import os
sys.path.append(os.path.dirname(os.path.dirname(os.path.dirname(__file__))))
from data.ingestion.db_client import supabase

MIN_OCCURRENCES = 2
MONTHLY_INTERVAL_DAYS = 25
WEEKLY_INTERVAL_DAYS = 6


def detect_subscriptions() -> List[Dict[str, Any]]:
    try:
        response = supabase.table('raw_transactions') \
            .select('*') \
            .eq('source', 'csv') \
            .execute()

        transactions = response.data
        if not transactions:
            return []

        merchant_data = defaultdict(list)
        for t in transactions:
            merchant_data[t['raw_text']].append(t['timestamp'])

        subscriptions = []
        for merchant, timestamps in merchant_data.items():
            if len(timestamps) < MIN_OCCURRENCES:
                continue

            interval_type = _detect_interval(timestamps)

            subscriptions.append({
                "merchant": merchant,
                "occurrences": len(timestamps),
                "interval_type": interval_type,
                "likely_subscription": True,
                "first_seen": min(timestamps),
                "last_seen": max(timestamps),
            })

        subscriptions.sort(key=lambda x: x['occurrences'], reverse=True)
        return subscriptions

    except Exception as e:
        print(f"❌ Subscription detection failed: {e}")
        return []


def _detect_interval(timestamps: List[str]) -> str:
    if len(timestamps) < 2:
        return "unknown"
    try:
        dates = sorted([datetime.fromisoformat(t.replace('Z', '+00:00')) for t in timestamps])
        gaps = [(dates[i+1] - dates[i]).days for i in range(len(dates)-1)]
        avg_gap = sum(gaps) / len(gaps)
        if avg_gap <= WEEKLY_INTERVAL_DAYS:
            return "weekly"
        elif avg_gap <= MONTHLY_INTERVAL_DAYS:
            return "monthly"
        else:
            return "irregular"
    except Exception:
        return "unknown"


def get_subscription_summary() -> Dict[str, Any]:
    subs = detect_subscriptions()
    return {
        "total_subscriptions": len(subs),
        "monthly": [s for s in subs if s['interval_type'] == 'monthly'],
        "weekly": [s for s in subs if s['interval_type'] == 'weekly'],
        "irregular": [s for s in subs if s['interval_type'] == 'irregular'],
        "subscriptions": subs,
    }


if __name__ == "__main__":
    print("🔄 Detecting Subscriptions...")
    summary = get_subscription_summary()

    print(f"\n📊 Subscription Summary:")
    print(f"   Total detected: {summary['total_subscriptions']}")
    print(f"   Monthly: {len(summary['monthly'])}")
    print(f"   Weekly:  {len(summary['weekly'])}")
    print(f"   Irregular: {len(summary['irregular'])}")

    if summary['subscriptions']:
        print(f"\n📋 All Subscriptions:")
        for sub in summary['subscriptions']:
            print(f"   {sub['merchant']:<20} | {sub['occurrences']:>3}x | {sub['interval_type']}")