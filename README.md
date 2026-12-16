  # AI Financial Intelligence Assistant

An AI-powered personal finance assistant with a **FastAPI + Supabase** backend and a **Flutter** mobile app. It ingests bank statements (CSV/PDF/SMS), categorizes transactions, predicts spending, scores financial health, detects subscriptions, runs an AI chat assistant (Groq), scans receipts, and automates round-up savings.

## Architecture

```
ai-financial-intelligence-assistant/
├── backend/                # FastAPI application
│   ├── main.py               # App entrypoint (creates the FastAPI app, mounts routers)
│   ├── routes/                # API endpoints (one router per feature)
│   ├── services/              # Business logic (AI, budget coach, subscriptions, receipts, round-up, etc.)
│   ├── middleware/             # Auth middleware
│   └── models/                # Pydantic / data models
├── ai_models/                 # Model training, inference, feature engineering for spending predictions
├── data/
│   ├── ingestion/              # CSV/PDF/SMS parsers, Supabase db client, deduplication
│   ├── processed/, raw/, samples/
├── mobile_app/finance_app/     # Flutter client app (iOS, Android, macOS, Web, Windows, Linux)
├── requirements.txt            # Python dependencies
└── .env                        # Backend secrets (Supabase + Groq) — not committed
```

**Data flow:** Flutter app → FastAPI backend → Supabase (Postgres + Auth) for persistence, and Groq (LLM) for AI chat / suggestions.

## Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Python | 3.11+ | Backend runtime |
| Flutter SDK | 3.x (stable channel) | `flutter doctor` should show no blocking issues |
| Xcode | latest | Required for iOS/macOS builds (macOS only) |
| Android Studio / SDK | latest | Required for Android builds |
| A Supabase project | — | Provides Postgres DB + Auth |
| A Groq API key | — | Powers the AI chat/insights features |

Check your Flutter setup any time with:
```bash
flutter doctor
```

## 1. Clone the repository

```bash
git clone <repo-url>
cd ai-financial-intelligence-assistant
```

## 2. Backend setup (FastAPI)

### 2.1 Create and activate a virtual environment

```bash
python3 -m venv venv
source venv/bin/activate        # macOS/Linux
# venv\Scripts\activate          # Windows
```

### 2.2 Install dependencies

```bash
pip install -r requirements.txt
```

### 2.3 Configure environment variables

Create a `.env` file in the project root (same level as `requirements.txt`):

```env
SUPABASE_URL=https://<your-project-ref>.supabase.co
SUPABASE_KEY=<your-supabase-anon-key>
SUPABASE_SERVICE_KEY=<your-supabase-service-role-key>

GROQ_API_KEY=<your-groq-api-key>
```

- `SUPABASE_URL` / `SUPABASE_KEY` — from your Supabase project's **Settings → API**.
- `SUPABASE_SERVICE_KEY` — the **service_role** key (server-side only, never expose it to the client).
- `GROQ_API_KEY` — from [console.groq.com](https://console.groq.com), used for the AI chat assistant, budget suggestions, and subscription verdicts.

> Your Supabase project needs the tables the app expects (transactions, users/profile, budgets, subscriptions, savings goals, receipts, etc.). Set these up via the Supabase SQL editor/table editor to match what `data/ingestion/db_client.py` and `backend/services/*` read/write before running the app end-to-end.

**Database migrations.** Run these files from `backend/migrations/` in order in the Supabase SQL editor. Each one is additive and safe to re-run:

| File | Adds |
|---|---|
| `001_transaction_pipeline.sql` | Extraction metadata, debit/credit direction, merchant normalization, categorization provenance and lookup tables |
| `002_feature_enhancements.sql` | Merchant identity, review inbox, Budget Coach cash-flow settings, Subscription Killer and round-up savings columns |
| `003_intelligence_features.sql` | `financial_goals`, `goal_contributions`, `financial_alerts` (all RLS-enabled), plus `user_profiles.alert_preferences` |
| `004_flexible_roundup.sql` | Round-up interval can be any whole ₹5–₹1000 (presets ₹10/₹50/₹100 or custom) |

If `003` hasn't been applied, the `/forecast`, `/goals`, `/alerts` and `/agent` routes return `503` with a hint to run it. The rest of the app keeps working.

### 2.4 Run the backend

```bash
uvicorn backend.main:app --reload --port 8000
```

- Root: [http://localhost:8000/](http://localhost:8000/)
- Interactive API docs (Swagger): [http://localhost:8000/docs](http://localhost:8000/docs)
- ReDoc: [http://localhost:8000/redoc](http://localhost:8000/redoc)
- Health check: [http://localhost:8000/health](http://localhost:8000/health)

### 2.5 Available API routes

| Prefix | Feature |
|---|---|
| `/auth` | Signup, login, logout, profile, onboarding |
| `/transactions` | CRUD + stats/summary for transactions |
| `/predict` | Category prediction, spending forecast, anomaly detection |
| `/insights` | Financial health score, subscriptions, spending breakdown |
| `/ai` | AI chat, budget suggestions, chat history/quota |
| `/budget` | Budget status, save, AI-suggested budgets |
| `/subscriptions` | Detect, list, cancel/restore, AI verdict, savings |
| `/savings` | Round-up savings goals, sweeps, history |
| `/receipts` | Receipt OCR parsing and saving |
| `/imports` | Import transactions from CSV / PDF / SMS |
| `/forecast` | Forward cash-flow forecast: balance before payday, lowest point, shortage warning |
| `/goals` | Financial goals planner: goals, contributions, required monthly saving, plan suggestions |
| `/alerts` | Unusual-spending and cash-flow alerts, scan, dismiss / "this was expected", sensitivity preferences |
| `/agent` | Proactive insights and the what-if simulator (`/agent/simulate`, `/agent/ask`), read-only |

## 3. Mobile app setup (Flutter)

```bash
cd mobile_app/finance_app
flutter pub get
```

### 3.1 Configure Supabase (client side)

Supabase URL/anon key are set in [lib/main.dart](mobile_app/finance_app/lib/main.dart) (`SUPABASE_URL` / `SUPABASE_ANON_KEY` constants). Replace them with your own project's values (the anon/publishable key is safe to ship in the client).

### 3.2 Configure the backend base URL

The app's `_baseUrl` (pointing at the FastAPI backend) is currently hardcoded to `http://localhost:8000` in each service file under [lib/services/](mobile_app/finance_app/lib/services/) (`api_service.dart`, `budget_service.dart`, `chat_service.dart`, `receipt_service.dart`, `savings_service.dart`, `subscription_service.dart`). Update it depending on how you're running the app:

| Target | `_baseUrl` |
|---|---|
| iOS Simulator / macOS desktop | `http://localhost:8000` (default, no change needed) |
| Android Emulator | `http://10.0.2.2:8000` |
| Physical device (iPhone/Android) | `http://<your-machine's-LAN-IP>:8000` (backend must be reachable on your network, and you may need to run `uvicorn` with `--host 0.0.0.0`) |

### 3.3 Firebase (push notifications)

`GoogleService-Info.plist` (iOS) and `google-services.json` (Android) are already checked into the repo for this Firebase project. If you're pointing at your own Firebase project, replace both files with ones downloaded from your Firebase console.

### 3.4 Run the app

List available devices:
```bash
flutter devices
```

If no iOS Simulator shows up, boot one first:
```bash
open -a Simulator
xcrun simctl boot "iPhone 17 Pro"   # or any simulator name from: xcrun simctl list devices
```

Then run:
```bash
flutter run
```

cd mobile_app/finance_app
flutter run -d "iPhone 17 Pro"

Pick your target device/simulator when prompted, or target one directly:
```bash
flutter run -d "iPhone 17 Pro"   # iOS Simulator
flutter run -d macos             # macOS desktop
flutter run -d chrome            # Web
```

For a physical iPhone, connect it via USB (or the same Wi-Fi network for wireless debugging), trust the computer on the device, and select it from `flutter devices` / the `flutter run` prompt. You'll need a valid Apple Developer signing team configured in Xcode (`open ios/Runner.xcworkspace` → Signing & Capabilities) for on-device builds.

## Tech stack

- **Backend:** FastAPI, Uvicorn, Pydantic, Supabase (Postgres + Auth), Groq (LLM), scikit-learn/pandas/numpy (predictions), pdfplumber/pdfminer.six (PDF statement parsing), fuzzywuzzy/RapidFuzz (merchant matching)
- **Mobile:** Flutter/Dart, Provider (state management), Supabase Flutter SDK, Firebase Cloud Messaging, fl_chart, image_picker + permission_handler (receipt scanning), qr_flutter + url_launcher (UPI round-up transfers)

## Troubleshooting

- **`flutter run` only lists macOS/Chrome, no iPhone:** No simulator is booted. Run `open -a Simulator` then `xcrun simctl boot "<device name>"` (see 3.4), or plug in a physical device.
- **Mobile app can't reach the backend:** Check the `_baseUrl` in `lib/services/*.dart` matches how you're running things (see 3.2), and confirm the backend is actually running (`curl http://localhost:8000/health`).
- **401/403 from the API:** Make sure you're signed in via `/auth/login` first and passing the resulting token — most routes are scoped to the authenticated user via `backend/middleware/auth_middleware.py`.
- **Supabase errors on startup:** Double-check `SUPABASE_URL`, `SUPABASE_KEY`, and `SUPABASE_SERVICE_KEY` in `.env`, and that the expected tables exist in your Supabase project.



Terminal 1 — Backend (FastAPI)

cd /Users/yaheshsmac/ai-financial-intelligence-assistant
source venv/bin/activate
uvicorn backend.main:app --reload --port 8000
Verify: curl http://localhost:8000/health — or open http://localhost:8000/docs for Swagger.

Terminal 2 — Flutter app

cd /Users/yaheshsmac/ai-financial-intelligence-assistant/mobile_app/finance_app
flutter pub get          # only needed after dependency changes
open -a Simulator        # boot a simulator if none is running
flutter run -d "iPhone 17 Pro"
Other targets: flutter run -d macos, flutter run -d chrome, or flutter devices to list what's connected.

The one thing that bites
_baseUrl is hardcoded to http://localhost:8000 in all six files under lib/services/ (api_service.dart:13, budget_service.dart:9, chat_service.dart:6, receipt_service.dart:9, savings_service.dart:8, subscription_service.dart). That works as-is for iOS Simulator and macOS. For anything else you must edit all six:

Target	_baseUrl
iOS Simulator / macOS	http://localhost:8000 (default)
Android Emulator	http://10.0.2.2:8000
Physical device	http://<your-LAN-IP>:8000 + run uvicorn with --host 0.0.0.0
Note your .env also has a GEMINI_API_KEY that the README doesn't document — worth checking whether it's actually in use, since the README only mentions Groq.# AI-Finance-App
#   F i n o r a _ A I  
 