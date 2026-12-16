import os
import joblib
import numpy as np
from typing import Dict, Any, List
from sklearn.ensemble import IsolationForest
from sklearn.preprocessing import StandardScaler

MODEL_DIR = os.path.join(os.path.dirname(os.path.dirname(__file__)), 'trained_models')
MODEL_PATH = os.path.join(MODEL_DIR, 'anomaly_detector.pkl')
SCALER_PATH = os.path.join(MODEL_DIR, 'anomaly_scaler.pkl')

NORMAL_SPENDING_SAMPLES = [
    250, 280, 300, 320, 290, 310, 330, 270,
    340, 300, 310, 295, 280, 315, 305, 285,
    150, 180, 200, 170, 160, 190, 175, 165,
    500, 520, 480, 510, 490, 530, 470, 515,
    900, 950, 980, 920, 960, 940, 970, 930,
]

ANOMALY_THRESHOLD = 0.1


def train_anomaly_detector() -> Dict[str, Any]:
    os.makedirs(MODEL_DIR, exist_ok=True)

    X = np.array(NORMAL_SPENDING_SAMPLES).reshape(-1, 1)

    scaler = StandardScaler()
    X_scaled = scaler.fit_transform(X)

    model = IsolationForest(
        contamination=ANOMALY_THRESHOLD,
        random_state=42,
        n_estimators=100,
    )
    model.fit(X_scaled)

    joblib.dump(model, MODEL_PATH)
    joblib.dump(scaler, SCALER_PATH)

    print(f"✅ Anomaly Detector trained successfully!")
    print(f"   Training samples: {len(X)}")
    print(f"   Contamination threshold: {ANOMALY_THRESHOLD * 100}%")

    return {
        "samples_trained": len(X),
        "contamination": ANOMALY_THRESHOLD,
        "model_path": MODEL_PATH,
    }


def detect_anomaly(amount: float) -> Dict[str, Any]:
    try:
        if not os.path.exists(MODEL_PATH):
            train_anomaly_detector()

        model = joblib.load(MODEL_PATH)
        scaler = joblib.load(SCALER_PATH)

        X = np.array([[amount]])
        X_scaled = scaler.transform(X)

        prediction = model.predict(X_scaled)[0]
        anomaly_score = model.score_samples(X_scaled)[0]

        is_anomaly = bool(prediction == -1)
        severity = "high" if anomaly_score < -0.5 else "medium" if is_anomaly else "none"

        return {
            "amount": amount,
            "is_anomaly": is_anomaly,
            "severity": severity,
            "anomaly_score": round(float(anomaly_score), 4),
            "message": f"⚠️ Unusual spending detected: ₹{amount}" if is_anomaly else f"✅ Normal spending: ₹{amount}",
        }

    except Exception as e:
        print(f"⚠️  Anomaly detection failed: {e}")
        return {
            "amount": amount,
            "is_anomaly": False,
            "severity": "none",
            "anomaly_score": 0.0,
            "message": "Detection unavailable",
        }


def detect_anomalies_batch(amounts: List[float]) -> List[Dict[str, Any]]:
    return [detect_anomaly(amount) for amount in amounts]


if __name__ == "__main__":
    print("🔍 Training Anomaly Detector...")
    results = train_anomaly_detector()

    test_amounts = [300, 350, 150, 500, 5000, 10000, 280, 1800, 320, 950]
    print(f"\n🔮 Testing anomaly detection:")
    for amount in test_amounts:
        result = detect_anomaly(amount)
        status = "🚨 ANOMALY" if result['is_anomaly'] else "✅ Normal "
        print(f"   ₹{amount:>6} → {status} (score: {result['anomaly_score']:>7.4f})")