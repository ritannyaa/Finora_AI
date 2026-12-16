import pandas as pd
import numpy as np
from typing import Optional
from db_client import supabase


def load_transactions() -> pd.DataFrame:
    try:
        response = supabase.table('raw_transactions').select('*').execute()
        if not response.data:
            return pd.DataFrame()
        return pd.DataFrame(response.data)
    except Exception as e:
        print(f"❌ Failed to load transactions: {e}")
        return pd.DataFrame()


def engineer_features(df: pd.DataFrame) -> pd.DataFrame:
    if df.empty:
        return df

    df = df.copy()

    df['timestamp'] = pd.to_datetime(df['timestamp'], errors='coerce')
    df['day_of_week'] = df['timestamp'].dt.dayofweek
    df['day_of_week_name'] = df['timestamp'].dt.day_name()
    df['day_of_month'] = df['timestamp'].dt.day
    df['month'] = df['timestamp'].dt.month
    df['month_name'] = df['timestamp'].dt.month_name()
    df['hour'] = df['timestamp'].dt.hour
    df['week_of_year'] = df['timestamp'].dt.isocalendar().week
    df['is_weekend'] = df['day_of_week'].isin([5, 6]).astype(int)
    df['quarter'] = df['timestamp'].dt.quarter

    return df


def get_merchant_frequency(df: pd.DataFrame) -> pd.DataFrame:
    if df.empty or 'raw_text' not in df.columns:
        return pd.DataFrame()

    freq = df['raw_text'].value_counts().reset_index()
    freq.columns = ['merchant', 'frequency']
    return freq


def get_daily_summary(df: pd.DataFrame) -> pd.DataFrame:
    if df.empty or 'timestamp' not in df.columns:
        return pd.DataFrame()

    df = engineer_features(df)
    daily = df.groupby(df['timestamp'].dt.date).size().reset_index()
    daily.columns = ['date', 'transaction_count']
    return daily


if __name__ == "__main__":
    print("🔧 Loading transactions from Supabase...")
    df = load_transactions()

    if df.empty:
        print("⚠️  No transactions found in database")
    else:
        print(f"✅ Loaded {len(df)} transactions")

        df = engineer_features(df)
        print(f"\n📊 Feature columns added:")
        new_cols = ['day_of_week', 'day_of_week_name', 'day_of_month',
                    'month', 'month_name', 'hour', 'is_weekend', 'quarter']
        for col in new_cols:
            if col in df.columns:
                print(f"   - {col}")

        freq = get_merchant_frequency(df)
        if not freq.empty:
            print(f"\n🏪 Top 5 merchants by frequency:")
            print(freq.head())