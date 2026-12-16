import os
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
for p in [PROJECT_ROOT, DATA_INGESTION]:
    if p not in sys.path:
        sys.path.insert(0, p)

from fastapi import APIRouter, HTTPException, Query

router = APIRouter()


def _get_category_model():
    from ai_models.model_training.category_classifier import (
        predict_category_with_confidence,
        train_category_classifier,
    )
    import os
    model_path = os.path.join(PROJECT_ROOT, 'ai_models', 'trained_models', 'category_classifier.pkl')
    if not os.path.exists(model_path):
        train_category_classifier()
    return predict_category_with_confidence


def _get_spending_model():
    from ai_models.model_training.spending_predictor import (
        predict_next_month_spending,
        train_spending_predictor,
    )
    import os
    model_path = os.path.join(PROJECT_ROOT, 'ai_models', 'trained_models', 'spending_predictor.pkl')
    if not os.path.exists(model_path):
        train_spending_predictor()
    return predict_next_month_spending


def _get_anomaly_model():
    from ai_models.model_training.anomaly_detector import (
        detect_anomaly,
        train_anomaly_detector,
    )
    import os
    model_path = os.path.join(PROJECT_ROOT, 'ai_models', 'trained_models', 'anomaly_detector.pkl')
    if not os.path.exists(model_path):
        train_anomaly_detector()
    return detect_anomaly


@router.get("/category", summary="Predict spending category for a merchant")
def get_category_prediction(
    description: str = Query(..., description="Merchant name or transaction description"),
):
    try:
        if not description.strip():
            raise HTTPException(status_code=400, detail="Description cannot be empty")
        predict_fn = _get_category_model()
        result = predict_fn(description)
        return {
            "description": description,
            "category": result["category"],
            "confidence": result["confidence"],
            "message": f"Categorized as '{result['category']}' with {result['confidence']:.1f}% confidence",
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/spending", summary="Predict next month spending")
def get_spending_prediction(
    current_month: int = Query(..., ge=1, le=24, description="Current month number (1-24)"),
):
    try:
        predict_fn = _get_spending_model()
        result = predict_fn(current_month)
        return {
            "current_month": result["current_month"],
            "next_month": result["next_month"],
            "predicted_spending": result["predicted_spending"],
            "budget_recommendations": {
                "safe_budget": result["budget_safe"],
                "strict_budget": result["budget_strict"],
            },
            "message": f"Predicted ₹{result['predicted_spending']:,.2f} for month {result['next_month']}",
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/anomaly", summary="Detect if a transaction amount is anomalous")
def check_anomaly(
    amount: float = Query(..., gt=0, description="Transaction amount in rupees"),
):
    try:
        detect_fn = _get_anomaly_model()
        result = detect_fn(amount)
        return {
            "amount": result["amount"],
            "is_anomaly": result["is_anomaly"],
            "severity": result["severity"],
            "anomaly_score": result["anomaly_score"],
            "message": result["message"],
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/full-analysis", summary="Get full AI analysis for a transaction")
def get_full_analysis(
    description: str = Query(..., description="Merchant name"),
    amount: float = Query(..., gt=0, description="Transaction amount"),
    current_month: int = Query(default=3, ge=1, le=24, description="Current month"),
):
    try:
        category_result = _get_category_model()(description)
        anomaly_result = _get_anomaly_model()(amount)
        spending_result = _get_spending_model()(current_month)
        return {
            "description": description,
            "amount": amount,
            "category": category_result,
            "anomaly": anomaly_result,
            "spending_forecast": spending_result,
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))