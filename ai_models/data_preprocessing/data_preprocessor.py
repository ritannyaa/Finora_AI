import pandas as pd
import numpy as np
from typing import Tuple
from sklearn.preprocessing import LabelEncoder


TRAINING_DATA = {
    'description': [
        'swiggy', 'zomato', 'dominos', 'mcdonalds', 'kfc',
        'uber', 'ola', 'rapido', 'metro', 'bus',
        'amazon', 'flipkart', 'myntra', 'nykaa', 'meesho',
        'netflix', 'spotify', 'hotstar', 'youtube', 'primevideo',
        'gym', 'pharmacy', 'hospital', 'doctor', 'medplus',
        'bookstore', 'udemy', 'coursera', 'school', 'college',
        'swiggy', 'zomato', 'uber', 'amazon', 'netflix',
        'dominos', 'ola', 'flipkart', 'spotify', 'gym',
    ],
    'amount': [
        350, 280, 450, 320, 290,
        150, 180, 90, 50, 30,
        1200, 950, 800, 650, 400,
        199, 129, 299, 0, 149,
        999, 450, 1500, 800, 350,
        750, 1999, 2999, 5000, 15000,
        420, 310, 200, 1450, 199,
        480, 160, 1100, 129, 999,
    ],
    'category': [
        'food', 'food', 'food', 'food', 'food',
        'transport', 'transport', 'transport', 'transport', 'transport',
        'shopping', 'shopping', 'shopping', 'shopping', 'shopping',
        'entertainment', 'entertainment', 'entertainment', 'entertainment', 'entertainment',
        'health', 'health', 'health', 'health', 'health',
        'education', 'education', 'education', 'education', 'education',
        'food', 'food', 'transport', 'shopping', 'entertainment',
        'food', 'transport', 'shopping', 'entertainment', 'health',
    ]
}


def prepare_training_data() -> pd.DataFrame:
    df = pd.DataFrame(TRAINING_DATA)
    return df


def encode_labels(df: pd.DataFrame) -> Tuple[pd.DataFrame, LabelEncoder]:
    le = LabelEncoder()
    df = df.copy()
    df['category_encoded'] = le.fit_transform(df['category'])
    return df, le


def get_category_list() -> list:
    return sorted(list(set(TRAINING_DATA['category'])))


if __name__ == "__main__":
    print("🔧 Preparing training data...")
    df = prepare_training_data()
    df, le = encode_labels(df)

    print(f"✅ Training data prepared: {len(df)} samples")
    print(f"\n📊 Category distribution:")
    print(df['category'].value_counts().to_string())
    print(f"\n🏷️  Categories: {le.classes_.tolist()}")
    print(f"\n📋 Sample data:")
    print(df.head(10).to_string(index=False))