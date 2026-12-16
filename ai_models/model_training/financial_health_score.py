import statistics
from typing import Dict, Any, List, Optional


# Weights sum to 1.0 when a budget exists; when there's no budget yet,
# BUDGET_WEIGHT's share is redistributed proportionally across the rest
# (see _weights_for) rather than counting against the user.
SAVINGS_WEIGHT = 0.35
BUDGET_WEIGHT = 0.20
SUBSCRIPTION_WEIGHT = 0.15
CONSISTENCY_WEIGHT = 0.15
ANOMALY_WEIGHT = 0.15

# Ordered highest-threshold-first — the first entry whose threshold the
# score meets or exceeds wins. (A dict of int-tuple ranges was used
# previously and had a gap: a score like 79.5 matched neither (60,79)
# nor (80,100) and fell through to "Unknown".)
HEALTH_LABELS = [
    (80, {"label": "Excellent", "emoji": "", "message": "Outstanding financial health! Keep it up!"}),
    (60, {"label": "Good",      "emoji": "", "message": "Good financial habits. Small improvements possible."}),
    (40, {"label": "Fair",      "emoji": "", "message": "Room for improvement. Review your subscriptions."}),
    (0,  {"label": "Poor",      "emoji": "", "message": "Urgent attention needed. Reduce unnecessary spending."}),
]


def _weights_for(has_budget: bool) -> Dict[str, float]:
    if has_budget:
        return {
            "savings": SAVINGS_WEIGHT,
            "budget": BUDGET_WEIGHT,
            "subscription": SUBSCRIPTION_WEIGHT,
            "consistency": CONSISTENCY_WEIGHT,
            "anomaly": ANOMALY_WEIGHT,
        }
    # No budget set — redistribute BUDGET_WEIGHT proportionally across
    # the other four instead of penalizing the user for not using
    # the Budget tab.
    remaining = SAVINGS_WEIGHT + SUBSCRIPTION_WEIGHT + CONSISTENCY_WEIGHT + ANOMALY_WEIGHT
    scale = 1.0 / remaining
    return {
        "savings": SAVINGS_WEIGHT * scale,
        "subscription": SUBSCRIPTION_WEIGHT * scale,
        "consistency": CONSISTENCY_WEIGHT * scale,
        "anomaly": ANOMALY_WEIGHT * scale,
    }


def _savings_score(total_income: float, total_spending: float) -> float:
    """0% saved -> 0, 10% -> 50, 20% -> 80 (the 50/30/20 rule's target),
    30%+ -> 100. Piecewise-linear between anchors."""
    if total_income <= 0:
        return 0.0
    ratio = (total_income - total_spending) / total_income * 100
    if ratio <= 0:
        return 0.0
    if ratio <= 10:
        return ratio / 10 * 50
    if ratio <= 20:
        return 50 + (ratio - 10) / 10 * 30
    if ratio <= 30:
        return 80 + (ratio - 20) / 10 * 20
    return 100.0


def _budget_score(budget_status: Optional[Dict]) -> Optional[float]:
    """How on-pace the user is against their own AI/self-set budget this
    month. None if they haven't set one up — caller drops the factor
    entirely rather than treating "no budget" as bad."""
    if not budget_status or not budget_status.get("has_budget"):
        return None

    total = budget_status.get("total") or {}
    monthly_limit = total.get("monthly_limit", 0)
    if not monthly_limit:
        return None

    current_day = budget_status.get("current_day", 1)
    days_in_month = budget_status.get("days_in_month", 30)
    expected_percentage = max(1.0, (current_day / days_in_month) * 100)
    percentage_used = total.get("percentage_used", 0)

    pace_ratio = percentage_used / expected_percentage
    if pace_ratio <= 1.0:
        return 100.0
    return max(0.0, 100.0 - (pace_ratio - 1.0) * 100)


def _subscription_score(monthly_subscription_cost: float, total_income: float) -> float:
    """Recurring commitments under ~10% of income is a common healthy
    guideline; score degrades smoothly past that."""
    if total_income <= 0:
        return 100.0
    load_ratio = monthly_subscription_cost / total_income * 100
    if load_ratio <= 10:
        return 100.0
    if load_ratio >= 30:
        return 0.0
    return 100.0 - (load_ratio - 10) / 20 * 100


def _consistency_score(monthly_spending_list: Optional[List[float]]) -> float:
    if not monthly_spending_list or len(monthly_spending_list) < 2:
        return 70.0  # not enough history yet — neutral, not penalized
    mean = statistics.mean(monthly_spending_list)
    stdev = statistics.stdev(monthly_spending_list)
    cv = (stdev / mean * 100) if mean > 0 else 100
    return max(0.0, 100.0 - cv)


def _anomaly_score(this_months_amounts: Optional[List[float]], historical_amounts: Optional[List[float]]) -> tuple:
    """Personalized outlier check: flags this month's transactions that
    are far above the user's OWN historical average, rather than
    scoring against a generic shared baseline. Returns (score, count)."""
    historical_amounts = historical_amounts or []
    this_months_amounts = this_months_amounts or []

    if len(historical_amounts) < 5 or not this_months_amounts:
        return 100.0, 0  # not enough personal history to judge yet

    mean = statistics.mean(historical_amounts)
    stdev = statistics.stdev(historical_amounts) if len(historical_amounts) > 1 else 0
    if stdev == 0:
        return 100.0, 0

    threshold = mean + 2 * stdev
    outliers = [a for a in this_months_amounts if a > threshold]
    anomaly_count = len(outliers)
    penalty = min(40.0, anomaly_count * 10.0)
    return max(0.0, 100.0 - penalty), anomaly_count


def calculate_health_score(
    total_spending: float,
    total_income: float,
    monthly_subscription_cost: float = 0.0,
    monthly_spending_list: Optional[List[float]] = None,
    this_months_amounts: Optional[List[float]] = None,
    historical_amounts: Optional[List[float]] = None,
    budget_status: Optional[Dict] = None,
) -> Dict[str, Any]:

    if total_income <= 0:
        return _build_score_result(0, {}, "Invalid income value")

    savings_score = _savings_score(total_income, total_spending)
    budget_score = _budget_score(budget_status)
    subscription_score = _subscription_score(monthly_subscription_cost, total_income)
    consistency_score = _consistency_score(monthly_spending_list)
    anomaly_score, anomaly_count = _anomaly_score(this_months_amounts, historical_amounts)

    weights = _weights_for(has_budget=budget_score is not None)

    final_score = (
        savings_score * weights["savings"] +
        subscription_score * weights["subscription"] +
        consistency_score * weights["consistency"] +
        anomaly_score * weights["anomaly"]
    )
    if budget_score is not None:
        final_score += budget_score * weights["budget"]
    final_score = max(0.0, min(100.0, final_score))

    savings_ratio = max(0.0, (total_income - total_spending) / total_income * 100)

    breakdown = {
        "savings_score": round(savings_score, 1),
        "subscription_score": round(subscription_score, 1),
        "consistency_score": round(consistency_score, 1),
        "anomaly_score": round(anomaly_score, 1),
        "savings_ratio": round(savings_ratio, 1),
    }
    if budget_score is not None:
        breakdown["budget_score"] = round(budget_score, 1)

    result = _build_score_result(round(final_score, 1), breakdown)
    result["anomaly_count"] = anomaly_count
    return result


def _build_score_result(score: float, breakdown: Dict, error: str = None) -> Dict[str, Any]:
    label_info = {"label": "Unknown", "emoji": "", "message": "Score unavailable"}

    for threshold, info in HEALTH_LABELS:
        if score >= threshold:
            label_info = info
            break

    return {
        "score": score,
        "label": label_info["label"],
        "emoji": label_info["emoji"],
        "message": label_info["message"],
        "breakdown": breakdown,
        "error": error,
    }


def get_improvement_tips(score_result: Dict[str, Any]) -> List[str]:
    tips = []
    breakdown = score_result.get("breakdown", {})

    if breakdown.get("savings_ratio", 100) < 20:
        tips.append("Try to save at least 20% of your income each month")
    if "budget_score" in breakdown and breakdown["budget_score"] < 70:
        tips.append("You're spending faster than your budget's pace this month — check the Budget tab")
    if breakdown.get("subscription_score", 100) < 70:
        tips.append("Your subscriptions are eating a large share of your income — review them in Subscriptions")
    if breakdown.get("anomaly_score", 100) < 80:
        tips.append(f"You have {score_result.get('anomaly_count', 'some')} unusually large transaction(s) this month — worth a second look")
    if breakdown.get("consistency_score", 100) < 60:
        tips.append("Try to maintain consistent monthly spending habits")
    if not tips:
        tips.append("Keep up the excellent financial habits!")

    return tips


if __name__ == "__main__":
    print("Testing Financial Health Score:")
    print("-" * 50)

    test_cases = [
        {
            "total_spending": 24000, "total_income": 30000,
            "monthly_subscription_cost": 800,
            "monthly_spending_list": [23000, 24500, 24000, 23800],
            "this_months_amounts": [499, 250, 1200, 899, 180],
            "historical_amounts": [499, 250, 899, 180, 300, 450, 600, 220],
            "budget_status": {
                "has_budget": True, "current_day": 15, "days_in_month": 30,
                "total": {"monthly_limit": 24000, "percentage_used": 45},
            },
        },
        {
            "total_spending": 29000, "total_income": 30000,
            "monthly_subscription_cost": 3000,
            "monthly_spending_list": [15000, 29000, 20000, 27000],
            "this_months_amounts": [499, 250, 15000, 899],
            "historical_amounts": [499, 250, 899, 180, 300],
            "budget_status": None,
        },
        {
            "total_spending": 20000, "total_income": 30000,
            "monthly_subscription_cost": 500,
            "monthly_spending_list": [19000, 20500, 20000, 19800],
            "budget_status": {
                "has_budget": True, "current_day": 10, "days_in_month": 30,
                "total": {"monthly_limit": 18000, "percentage_used": 90},
            },
        },
    ]

    for case in test_cases:
        result = calculate_health_score(**case)
        tips = get_improvement_tips(result)
        print(f"\n  Spending: Rs.{case['total_spending']:>6} | Income: Rs.{case['total_income']}")
        print(f"  Score: {result['score']}/100 {result['label']}")
        print(f"  Breakdown: {result['breakdown']}")
        print(f"  {result['message']}")
        for tip in tips:
            print(f"  - {tip}")
