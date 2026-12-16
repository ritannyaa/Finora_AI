import os
import joblib
import numpy as np
from typing import Dict, Any
from sklearn.linear_model import LinearRegression
from sklearn.preprocessing import StandardScaler
from sklearn.metrics import mean_absolute_error, r2_score

MODEL_DIR = os.path.join(os.path.dirname(os.path.dirname(__file__)), 'trained_models')
MODEL_PATH = os.path.join(MODEL_DIR, 'spending_predictor.pkl')
SCALER_PATH = os.path.join(MODEL_DIR, 'spending_scaler.pkl')

HISTORICAL_DATA = {
    'months': list(range(1, 25)),
    'spending': [
        8000, 9500, 7800, 10200, 9800, 11000,
        10500, 9200, 11500, 10800, 12000, 11200,
        10000, 11500, 9500, 12200, 11800, 13000,
        12500, 11200, 13500, 12800, 14000, 13200,
    ]
}


def train_spending_predictor() -> Dict[str, Any]:
    os.makedirs(MODEL_DIR, exist_ok=True)

    X = np.array(HISTORICAL_DATA['months']).reshape(-1, 1)
    y = np.array(HISTORICAL_DATA['spending'])

    scaler = StandardScaler()
    X_scaled = scaler.fit_transform(X)

    model = LinearRegression()
    model.fit(X_scaled, y)

    y_pred = model.predict(X_scaled)
    mae = mean_absolute_error(y, y_pred)
    r2 = r2_score(y, y_pred)

    joblib.dump(model, MODEL_PATH)
    joblib.dump(scaler, SCALER_PATH)

    print(f"✅ Spending Predictor trained successfully!")
    print(f"   Mean Absolute Error: ₹{mae:.0f}")
    print(f"   R² Score: {r2:.3f}")

    return {
        "mae": mae,
        "r2_score": r2,
        "model_path": MODEL_PATH,
    }


def predict_next_month_spending(current_month: int) -> Dict[str, Any]:
    try:
        if not os.path.exists(MODEL_PATH):
            train_spending_predictor()

        model = joblib.load(MODEL_PATH)
        scaler = joblib.load(SCALER_PATH)

        next_month = current_month + 1
        X_next = np.array([[next_month]])
        X_scaled = scaler.transform(X_next)

        prediction = model.predict(X_scaled)[0]
        prediction = max(0, round(prediction, 2))

        budget_safe = round(prediction * 0.9, 2)
        budget_strict = round(prediction * 0.8, 2)

        return {
            "current_month": current_month,
            "next_month": next_month,
            "predicted_spending": prediction,
            "budget_safe": budget_safe,
            "budget_strict": budget_strict,
        }

    except Exception as e:
        print(f"⚠️  Prediction failed: {e}")
        return {
            "current_month": current_month,
            "next_month": current_month + 1,
            "predicted_spending": 0.0,
            "budget_safe": 0.0,
            "budget_strict": 0.0,
        }


if __name__ == "__main__":
    print("💰 Training Spending Predictor...")
    results = train_spending_predictor()

    print(f"\n🔮 Predictions for next 3 months:")
    for month in [12, 13, 14]:
        pred = predict_next_month_spending(month)
        print(f"   Month {pred['next_month']:>2}: ₹{pred['predicted_spending']:>10,.2f}  "
              f"(Safe budget: ₹{pred['budget_safe']:>10,.2f})")