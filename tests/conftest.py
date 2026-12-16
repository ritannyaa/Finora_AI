import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for p in (ROOT, os.path.join(ROOT, 'data', 'ingestion')):
    if p not in sys.path:
        sys.path.insert(0, p)


# Tests must never reach the real Supabase project in .env. Service modules
# do `from db_client import supabase` at import time; give them a stand-in
# that fails loudly if a test forgets to stub a query.
import types  # noqa: E402


class _NoDatabase:
    def __getattr__(self, name):
        raise RuntimeError(f'Test tried to use the database (supabase.{name}); stub it instead.')


if 'db_client' not in sys.modules:
    _fake = types.ModuleType('db_client')
    _fake.supabase = _NoDatabase()
    sys.modules['db_client'] = _fake
