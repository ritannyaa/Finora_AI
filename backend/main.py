import os
import sys
import time

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

# Add data/ingestion to path so db_client and other modules can be found
DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from backend.routes import transactions, predictions, insights, auth, ai_chat, budget, subscriptions, savings, receipts, imports
from backend.routes import forecast, goals, alerts, agent

app = FastAPI(
    title="AI Financial Intelligence API",
    description="Startup-level backend API for AI-powered personal finance assistant",
    version="1.0.0",
    docs_url="/docs",
    redoc_url="/redoc",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.middleware("http")
async def add_process_time_header(request: Request, call_next):
    start_time = time.time()
    response = await call_next(request)
    process_time = time.time() - start_time
    response.headers["X-Process-Time"] = str(round(process_time * 1000, 2))
    return response


@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception):
    return JSONResponse(
        status_code=500,
        content={
            "error": "Internal server error",
            "detail": str(exc),
            "path": str(request.url),
        }
    )

app.include_router(transactions.router, prefix="/transactions", tags=["Transactions"])
app.include_router(predictions.router, prefix="/predict", tags=["AI Predictions"])
app.include_router(insights.router, prefix="/insights", tags=["Financial Insights"])
app.include_router(auth.router, prefix="/auth", tags=["Authentication"])
app.include_router(ai_chat.router, prefix="/ai", tags=["AI Assistant"])
app.include_router(budget.router, prefix="/budget", tags=["Budget Coach"])
app.include_router(subscriptions.router, prefix="/subscriptions", tags=["Subscription Killer"])
app.include_router(savings.router, prefix="/savings", tags=["Round-Up Savings"])
app.include_router(receipts.router, prefix="/receipts", tags=["Receipt Scanner"])
app.include_router(imports.router, prefix="/imports", tags=["File Import"])
app.include_router(forecast.router, prefix="/forecast", tags=["Cash Flow Intelligence"])
app.include_router(goals.router, prefix="/goals", tags=["Financial Goals Planner"])
app.include_router(alerts.router, prefix="/alerts", tags=["Financial Alerts"])
app.include_router(agent.router, prefix="/agent", tags=["Finora AI Agent"])

@app.get("/", tags=["Root"])
def root():
    return {
        "message": "AI Financial Intelligence API is running!",
        "version": "1.0.0",
        "status": "healthy",
        "docs": "/docs",
    }


@app.get("/health", tags=["Root"])
def health_check():
    return {
        "status": "healthy",
        "api_version": "1.0.0",
        "timestamp": time.time(),
    }