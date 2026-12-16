"""
Generate a realistic bank statement CSV for manually testing the
intelligence features (cash-flow forecast, goals, unusual-spending alerts,
AI agent). Dates are relative to today, so the file is always "fresh".

    python data/samples/make_intelligence_test_statement.py
    -> data/samples/intelligence_test_statement.csv

What's inside (about 120 days of history, deterministic):
  * Salary ₹75,000 on the 1st, home-loan EMI ₹22,000 on the 2nd, rent ₹18,000 on the 3rd
  * Three monthly bills falling 2, 4 and 6 days after today (so "upcoming payments" shows)
  * Everyday spending: Swiggy/Zomato, Uber, BigBasket, Amazon, BookMyShow
  * Planted unusual activity in the last few days:
      - CROMA electronics ₹42,999            -> "large transaction"
      - Swiggy ₹1,850 (usual ~₹300)           -> "unusual for this merchant"
      - Extra Zomato orders this month        -> "food spending surge" (from day 3 of the month)
  * A Closing Balance column, so the forecast knows your balance.

Import it into a TEST account only; it adds made-up transactions.
"""
import csv
import random
from datetime import date, timedelta
from pathlib import Path

OUT = Path(__file__).with_name('intelligence_test_statement.csv')
HISTORY_DAYS = 120
START_BALANCE = 60000.0


def dom(offset: int, today: date) -> int:
    """Day-of-month `offset` days after today, kept within 1..28."""
    return ((today.day + offset - 1) % 28) + 1


def build(today: date):
    rnd = random.Random(42)
    start = today - timedelta(days=HISTORY_DAYS)
    netflix_day, airtel_day, fiber_day = dom(2, today), dom(4, today), dom(6, today)
    rows = []  # (date, narration, debit, credit)

    d = start
    while d < today:  # history up to yesterday
        if d.day == 1:
            rows.append((d, 'SALARY CREDIT NEFT ACME TECHNOLOGIES', None, 75000.00))
        if d.day == 2:
            rows.append((d, 'HDFC HOME LOAN EMI ACH DEBIT', 22000.00, None))
        if d.day == 3:
            rows.append((d, 'UPI/SURESH B/RENT', 18000.00, None))
        if d.day == netflix_day:
            rows.append((d, 'NETFLIX.COM SUBSCRIPTION', 649.00, None))
        if d.day == airtel_day:
            rows.append((d, 'AIRTEL POSTPAID BILL', 799.00, None))
        if d.day == fiber_day:
            rows.append((d, 'ACT FIBERNET BROADBAND', 1199.00, None))

        if rnd.random() < 0.7:
            rows.append((d, rnd.choice(['SWIGGY BANGALORE', 'ZOMATO ONLINE ORDER']), float(rnd.randint(180, 450)), None))
        if rnd.random() < 0.5:
            rows.append((d, 'UBER INDIA TRIP', float(rnd.randint(90, 280)), None))
        if d.weekday() == 6:
            rows.append((d, 'BIGBASKET GROCERIES', float(rnd.randint(1100, 1900)), None))
        if (d - start).days % 10 == 4:
            rows.append((d, 'AMAZON PAY INDIA SHOPPING', float(rnd.randint(400, 2200)), None))
        if (d - start).days % 15 == 7:
            rows.append((d, 'BOOKMYSHOW TICKETS', float(rnd.randint(350, 700)), None))
        d += timedelta(days=1)

    # ---- planted unusual activity (recent, so the 35-day scan sees it) ----
    rows.append((today - timedelta(days=2), 'CROMA RETAIL ELECTRONICS', 42999.00, None))
    rows.append((today - timedelta(days=1), 'SWIGGY BANGALORE', 1850.00, None))
    month_start = today.replace(day=1)
    extra = [month_start + timedelta(days=i) for i in range((today - month_start).days)]
    for day in extra[:6]:
        rows.append((day, 'ZOMATO ONLINE ORDER', 900.00, None))

    rows.sort(key=lambda r: r[0])
    bal = START_BALANCE
    out = []
    for dt, narr, dr, cr in rows:
        bal += (cr or 0) - (dr or 0)
        out.append([dt.strftime('%d/%m/%Y'), narr,
                    f'{dr:.2f}' if dr else '', f'{cr:.2f}' if cr else '', f'{bal:.2f}'])
    return out, bal


def main():
    today = date.today()
    rows, closing = build(today)
    with OUT.open('w', newline='') as f:
        w = csv.writer(f)
        w.writerow(['Date', 'Narration', 'Withdrawal Amt', 'Deposit Amt', 'Closing Balance'])
        w.writerows(rows)
    print(f'Wrote {len(rows)} transactions to {OUT}')
    print(f'Closing balance: ₹{closing:,.2f}')
    if today.day < 3:
        print('Note: it is day 1-2 of the month, so the food-surge alert will not appear yet (needs day 3+).')


if __name__ == '__main__':
    main()
