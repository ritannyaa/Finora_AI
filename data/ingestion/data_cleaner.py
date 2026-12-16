import re

def clean_merchant(merchant_name: str) -> str:
    if not merchant_name or not isinstance(merchant_name, str):
        return ""
    lowercased = merchant_name.lower()
    special_removed = re.sub(r'[^a-z0-9\s]', ' ', lowercased)
    stripped = special_removed.strip()
    normalized = re.sub(r'\s+', ' ', stripped)
    return normalized


def clean_amount(amount_str: str) -> float:
    if not amount_str:
        return 0.0
    cleaned = re.sub(r'[^\d.]', '', str(amount_str))
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


def clean_date(date_str: str) -> str:
    if not date_str:
        return ""
    return date_str.strip()


if __name__ == "__main__":
    test_merchants = [
        "SWIGGY*PAYMENT",
        "SWIGGYBLR",
        "Amazon@India",
        "UBER   INDIA",
        "Zomato#ORDER",
        "NETFLIX.COM",
        "",
        None,
    ]
    print("Testing clean_merchant function:")
    print("-" * 40)
    for merchant in test_merchants:
        result = clean_merchant(merchant) if merchant is not None else clean_merchant("")
        print(f"  '{merchant}' → '{result}'")

    print("\nTesting clean_amount function:")
    print("-" * 40)
    test_amounts = ["₹350", "1,200.50", "INR 500", "abc", ""]
    for amount in test_amounts:
        print(f"  '{amount}' → {clean_amount(amount)}")