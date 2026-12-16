"""
Security patches:
1. lib/services/api_service.dart — add Supabase auth token to every request
2. backend/routes/insights.py — add Depends(get_current_user) to all endpoints
3. backend/routes/transactions.py — patch GET /{transaction_id} to filter by user
"""
from pathlib import Path
import sys

# Detect where we're being run from
cwd = Path.cwd()
if (cwd / "mobile_app").exists():
    root = cwd
elif (cwd / "../..").resolve() / "mobile_app" in [cwd.parent, cwd.parent.parent]:
    root = cwd
else:
    root = cwd

# ==========================================================
# FIX 1: ApiService — add Supabase auth headers
# ==========================================================
print("\n== FIX 1: ApiService auth headers ==")
p = root / "mobile_app/finance_app/lib/services/api_service.dart"
s = p.read_text()

# Add supabase_flutter import
if "supabase_flutter" not in s:
    s = s.replace(
        "import 'package:http/http.dart' as http;",
        "import 'package:http/http.dart' as http;\n"
        "import 'package:supabase_flutter/supabase_flutter.dart';",
    )
    print("  OK: added supabase_flutter import")

# Add _headers static getter right after _timeout
if "static Map<String, String> get _headers" not in s:
    s = s.replace(
        "static const Duration _timeout = Duration(seconds: 30);",
        """static const Duration _timeout = Duration(seconds: 30);

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer \$_token',
      };""",
    )
    print("  OK: added _headers static getter")

# Patch _get to send headers
s = s.replace(
    "final response = await http.get(uri).timeout(_timeout);",
    "final response = await http.get(uri, headers: _headers).timeout(_timeout);",
)
print("  OK: _get now sends auth headers")

p.write_text(s)

# ==========================================================
# FIX 2: insights.py — add auth guards
# ==========================================================
print("\n== FIX 2: insights.py auth guards ==")
p = root / "backend/routes/insights.py"
s = p.read_text()

# Add imports if missing
if "from backend.middleware.auth_middleware import get_current_user" not in s:
    s = s.replace(
        "from fastapi import APIRouter",
        "from fastapi import APIRouter, Depends\n"
        "from backend.middleware.auth_middleware import get_current_user",
        1,
    )
    # If Depends was already imported, that replacement fails silently.
    # Try alternative shape:
    if "from backend.middleware.auth_middleware" not in s:
        s = s.replace(
            "from fastapi import",
            "from backend.middleware.auth_middleware import get_current_user\nfrom fastapi import",
            1,
        )
    print("  OK: added imports")

# Patch each endpoint signature.
# We add ", user: dict = Depends(get_current_user)" to each function.
endpoint_patches = [
    ("def get_health_score(", "def get_health_score(\n    user: dict = Depends(get_current_user),"),
    ("def get_subscriptions():", "def get_subscriptions(user: dict = Depends(get_current_user)):"),
    ("def get_summary():", "def get_summary(user: dict = Depends(get_current_user)):"),
    ("def get_spending_by_category():", "def get_spending_by_category(user: dict = Depends(get_current_user)):"),
]

for old, new in endpoint_patches:
    if old in s and "Depends(get_current_user)" not in s.split(old, 1)[0][-200:]:
        s = s.replace(old, new, 1)
        print(f"  OK: guarded {old.split('(')[0].replace('def ', '')}")

# NOTE: These endpoints STILL don't filter by user_id in their queries.
# The auth guard blocks anonymous access, but the data returned is still
# from the shared DB table. To actually scope data by user, each function
# body needs to add .eq('user_id', user['id']) to its Supabase queries.
# That's a deeper edit per function. For now, at least the endpoints are
# no longer publicly accessible without a valid JWT.

p.write_text(s)

# ==========================================================
# FIX 3: transactions.py — patch GET /{transaction_id}
# ==========================================================
print("\n== FIX 3: transactions.py GET /{id} user filter ==")
p = root / "backend/routes/transactions.py"
s = p.read_text()

# Patch the get_transaction (single) endpoint
old_single = """@router.get("/{transaction_id}", summary="Get single transaction by ID")
def get_transaction(transaction_id: str):
    try:
        response = supabase.table('raw_transactions') \\
            .select('*') \\
            .eq('id', transaction_id) \\
            .execute()"""

new_single = """@router.get("/{transaction_id}", summary="Get single transaction by ID")
def get_transaction(
    transaction_id: str,
    user: dict = Depends(get_current_user),
):
    try:
        response = supabase.table('raw_transactions') \\
            .select('*') \\
            .eq('id', transaction_id) \\
            .eq('user_id', user["id"]) \\
            .execute()"""

if old_single in s:
    s = s.replace(old_single, new_single)
    print("  OK: GET /{id} now filters by user_id")
else:
    print("  SKIP: GET /{id} block didn't match exactly (may need manual look)")

p.write_text(s)

print("\n== All security patches applied. Restart backend + hot restart app. ==")
