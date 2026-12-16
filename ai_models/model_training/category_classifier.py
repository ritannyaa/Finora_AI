import os
import joblib
import numpy as np
from typing import Optional
from sklearn.naive_bayes import MultinomialNB
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.model_selection import train_test_split, cross_val_score
from sklearn.metrics import accuracy_score, classification_report
import sys
sys.path.append(os.path.dirname(os.path.dirname(os.path.dirname(__file__))))
from ai_models.data_preprocessing.data_preprocessor import prepare_training_data, encode_labels

MODEL_DIR = os.path.join(os.path.dirname(os.path.dirname(__file__)), 'trained_models')
MODEL_PATH = os.path.join(MODEL_DIR, 'category_classifier.pkl')
VECTORIZER_PATH = os.path.join(MODEL_DIR, 'category_vectorizer.pkl')
ENCODER_PATH = os.path.join(MODEL_DIR, 'category_label_encoder.pkl')


def train_category_classifier() -> dict:
    os.makedirs(MODEL_DIR, exist_ok=True)

    df = prepare_training_data()
    df, le = encode_labels(df)

    vectorizer = TfidfVectorizer(
        ngram_range=(1, 2),
        max_features=500,
        lowercase=True,
    )

    X = vectorizer.fit_transform(df['description'])
    y = df['category_encoded']

    X_train, X_test, y_train, y_test = train_test_split(
        X, y, test_size=0.2, random_state=42, stratify=y
    )

    model = MultinomialNB(alpha=0.1)
    model.fit(X_train, y_train)

    y_pred = model.predict(X_test)
    accuracy = accuracy_score(y_test, y_pred)

    cv_scores = cross_val_score(model, X, y, cv=3)
    cv_mean = cv_scores.mean()

    joblib.dump(model, MODEL_PATH)
    joblib.dump(vectorizer, VECTORIZER_PATH)
    joblib.dump(le, ENCODER_PATH)

    print(f"✅ Category Classifier trained successfully!")
    print(f"   Test Accuracy:  {accuracy * 100:.1f}%")
    print(f"   CV Mean Score:  {cv_mean * 100:.1f}%")
    print(f"\n📊 Classification Report:")
    print(classification_report(y_test, y_pred, target_names=le.classes_))

    return {
        "accuracy": accuracy,
        "cv_score": cv_mean,
        "model_path": MODEL_PATH,
    }


def predict_category(description: str) -> str:
    try:
        if not os.path.exists(MODEL_PATH):
            train_category_classifier()

        model = joblib.load(MODEL_PATH)
        vectorizer = joblib.load(VECTORIZER_PATH)
        le = joblib.load(ENCODER_PATH)

        X = vectorizer.transform([description.lower().strip()])
        prediction = model.predict(X)
        category = le.inverse_transform(prediction)[0]

        return category

    except Exception as e:
        print(f"⚠️  Prediction failed: {e}")
        return "unknown"


def predict_category_with_confidence(description: str) -> dict:
    try:
        model = joblib.load(MODEL_PATH)
        vectorizer = joblib.load(VECTORIZER_PATH)
        le = joblib.load(ENCODER_PATH)

        X = vectorizer.transform([description.lower().strip()])
        probabilities = model.predict_proba(X)[0]
        prediction = model.predict(X)[0]

        category = le.inverse_transform([prediction])[0]
        confidence = float(max(probabilities) * 100)

        return {
            "category": category,
            "confidence": round(confidence, 2),
        }

    except Exception as e:
        return {"category": "unknown", "confidence": 0.0}


if __name__ == "__main__":
    print("🤖 Training Category Classifier...")
    results = train_category_classifier()

    print(f"\n🔮 Testing predictions:")
    test_items = [
        "swiggy", "uber", "amazon", "netflix",
        "gym", "bookstore", "zomato", "spotify"
    ]
    for item in test_items:
        result = predict_category_with_confidence(item)
        print(f"   {item:<15} → {result['category']:<15} ({result['confidence']:.1f}% confidence)")