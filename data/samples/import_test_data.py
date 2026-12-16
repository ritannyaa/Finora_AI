"""
Import the intelligence test statement into a Finora account from the Mac
terminal (no need to copy files into the iPhone simulator).

    ./venv/bin/python data/samples/import_test_data.py

It asks for the TEST account's email and password, logs in to the local
backend (http://localhost:8000) and uploads intelligence_test_statement.csv.
The password is typed hidden and is not stored anywhere.
"""
import getpass
import sys
from pathlib import Path

import requests

API = 'http://localhost:8000'
CSV = Path(__file__).with_name('intelligence_test_statement.csv')


def main():
    if not CSV.exists():
        sys.exit(f'Test file not found: {CSV}\nRun: ./venv/bin/python data/samples/make_intelligence_test_statement.py')
    try:
        requests.get(f'{API}/health', timeout=5).raise_for_status()
    except Exception:
        sys.exit('The backend is not running. Start it with: uvicorn backend.main:app --reload --port 8000')

    email = input('Test account email: ').strip()
    password = getpass.getpass('Password (hidden while you type): ')

    r = requests.post(f'{API}/auth/login', json={'email': email, 'password': password}, timeout=30)
    if r.status_code != 200:
        sys.exit(f'Login failed ({r.status_code}): {r.json().get("detail", r.text)}')
    token = (r.json().get('session') or {}).get('access_token')
    if not token:
        sys.exit('Login worked but no token came back. Has this account confirmed its email?')

    print('Logged in. Uploading test data… (this can take up to a minute)')
    with CSV.open('rb') as f:
        r = requests.post(f'{API}/imports/csv', headers={'Authorization': f'Bearer {token}'},
                          files={'file': (CSV.name, f, 'text/csv')}, timeout=300)
    if r.status_code != 200:
        sys.exit(f'Import failed ({r.status_code}): {r.json().get("detail", r.text)}')
    data = r.json()
    print(f'✅ Done! Imported {data.get("imported", "?")} transactions'
          + (f', skipped {data["duplicates"]} duplicates' if data.get('duplicates') else '') + '.')
    print('Now open the app and pull down on the Home screen to refresh.')


if __name__ == '__main__':
    main()
