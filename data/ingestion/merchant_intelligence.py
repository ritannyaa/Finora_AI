from typing import Optional, List
from fuzzywuzzy import fuzz, process
from data_cleaner import clean_merchant

KNOWN_MERCHANTS: List[str] = [
    "swiggy",
    "uber",
    "amazon prime",
    "amazon",
    "netflix",
    "zomato",
    "spotify",
    "flipkart",
    "dominos",
    "bigbazaar",
    "gym",
    "bookstore",
    "coffeeshop",
    "ola",
    "phonepe",
    "gpay",
    "paytm",
    "myntra",
    "nykaa",
    "blinkit",
    "zepto",
    "dunzo",
    "swiggyinstamart",
    "hotstar",
    "primevideo",
    "youtube",
]

FUZZY_THRESHOLD: int = 80


def match_merchant(raw_name: str) -> str:
    if not raw_name:
        return ""
    cleaned = clean_merchant(raw_name)
    if not cleaned:
        return raw_name.lower().strip()
    if cleaned in KNOWN_MERCHANTS:
        return cleaned
    result = process.extractOne(
        cleaned,
        KNOWN_MERCHANTS,
        scorer=fuzz.partial_ratio
    )
    if result and result[1] >= FUZZY_THRESHOLD:
        return result[0]
    return cleaned


def add_merchant(merchant_name: str) -> bool:
    cleaned = clean_merchant(merchant_name)
    if cleaned and cleaned not in KNOWN_MERCHANTS:
        KNOWN_MERCHANTS.append(cleaned)
        return True
    return False


def get_all_merchants() -> List[str]:
    return sorted(KNOWN_MERCHANTS)


if __name__ == "__main__":
    test_names = [
        "SWIGGYBLR",
        "SWIGGY*PAYMENT",
        "UBER INDIA",
        "Amazon@India",
        "NETFLIX.COM",
        "ZOMATO ORDER",
        "FLIPKART INTERNET",
        "DOMINOS PIZZA",
        "BIG BAZAAR RETAIL",
        "SPOTIFY AB",
    ]
    print("Testing Merchant Intelligence Engine:")
    print("-" * 50)
    for name in test_names:
        matched = match_merchant(name)
        print(f"  {name:<30} → {matched}")

    print(f"\nTotal known merchants: {len(get_all_merchants())}")