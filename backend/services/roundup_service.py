"""
Round-Up Savings Service
Rounds each spend up to the user's interval (₹10 / ₹50 / ₹100 or a custom
₹5–₹1000) and sets the difference aside
for the user's active savings goal, then tracks the real UPI transfer that
moves that money into savings.

Money model
  roundups          one row per transaction (unique), status saved | skipped
  savings_transfers one row per transfer: pending -> confirmed | cancelled
  goal.current_amount  = sum of CONFIRMED transfers (money that really moved)
  pending_transfer     = saved round-ups not yet in a confirmed transfer

Safety rules
  * a transaction is rounded up at most once (unique index + upsert-ignore),
    at the interval in force when it was first processed
  * a fully refunded purchase's unsent round-up is reversed (skipped/refunded)
  * no round-ups while paused (pause windows by transaction date)
  * never more than max_monthly_roundup per calendar month
  * transfers below min_transfer_amount are refused
  * a transfer that would take the known balance under low_balance_threshold
    is refused; if no balance is known the transfer proceeds and says so
  * transfer create / confirm / cancel are single database transactions
"""

import os
import sys
from datetime import datetime, date, timedelta
from typing import Dict, List, Optional, Set
from math import ceil

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from db_client import supabase

# Debits that are not purchases and must never be rounded up.
ROUNDUP_EXCLUDED_KEYS = {'card_payment', 'bank_charges'}
RECONCILE_WINDOW_DAYS = 3

MIGRATION_HINT = "Run backend/migrations/002_feature_enhancements.sql in the Supabase SQL editor."


def _d(v) -> Optional[date]:
    if isinstance(v, datetime):
        return v.date()
    if isinstance(v, date):
        return v
    try:
        return date.fromisoformat(str(v)[:10])
    except (TypeError, ValueError):
        return None


def _num(v) -> Optional[float]:
    try:
        return float(v) if v is not None else None
    except (TypeError, ValueError):
        return None


def in_pause(day: Optional[date], windows: List[Dict]) -> bool:
    """Pause windows are [from, to) by date; an open window has to = None."""
    if not day:
        return False
    for w in windows or []:
        start, end = _d(w.get('from')), _d(w.get('to'))
        if start and day >= start and (end is None or day < end):
            return True
    return False


def refunded_totals(credits: List[Dict]) -> Dict[str, float]:
    """Pure: {purchase_id: total refunded} from credit rows linked via refund_of."""
    out: Dict[str, float] = {}
    for c in credits or []:
        origin = c.get('refund_of')
        if not origin or c.get('direction', 'credit') != 'credit':
            continue
        out[origin] = round(out.get(origin, 0.0) + (_num(c.get('amount')) or 0), 2)
    return out


def fully_refunded(amount: Optional[float], refunded: Optional[float]) -> bool:
    """A purchase is fully refunded when its linked refunds cover the whole amount."""
    return bool(amount) and refunded is not None and refunded + 0.01 >= amount


def refund_reversals(roundup_rows: List[Dict], refunded: Dict[str, float]) -> List[str]:
    """
    Pure: ids of round-ups to reverse because their purchase was fully
    refunded. Only saved round-ups not yet reserved for a transfer qualify:
    money already reserved or moved is never clawed back.
    """
    out = []
    for r in roundup_rows:
        tid = r.get('transaction_id')
        if not tid or r.get('status', 'saved') != 'saved' or r.get('transfer_id'):
            continue
        if fully_refunded(_num(r.get('original_amount')), refunded.get(tid)):
            out.append(r['id'])
    return out


def plan_roundups(
    transactions: List[Dict],
    goal: Dict,
    processed_ids: Set[str],
    excluded_ids: Set[str],
    month_saved: Dict[str, float],
    refunded: Optional[Dict[str, float]] = None,
) -> List[Dict]:
    """
    Pure: the round-up rows to record for `transactions`. Rows that should
    never be considered (credits, card bill payments, savings transfers,
    unresolved probable duplicates, already processed) produce nothing;
    paused / capped / exact-amount / fully refunded ones are recorded as
    'skipped' so they are not re-evaluated later. `month_saved`
    ({'YYYY-MM': saved}) is updated. `refunded` is {purchase_id: refunded}.
    """
    level = goal.get('roundup_level') or 10
    cap = _num(goal.get('max_monthly_roundup'))
    windows = goal.get('pause_windows') or []
    refunded = refunded or {}
    rows = []
    for tx in sorted(transactions, key=lambda t: (str(t.get('transaction_date') or ''), str(t.get('id')))):
        tid = tx.get('id')
        amount = _num(tx.get('amount')) or 0
        if not tid or tid in processed_ids or amount <= 0:
            continue
        if tx.get('direction', 'debit') != 'debit' or tx.get('merchant_key') in ROUNDUP_EXCLUDED_KEYS:
            continue
        if tid in excluded_ids:
            continue
        if tx.get('duplicate_of') and tx.get('review_status') == 'pending':
            continue  # decided once the user resolves the duplicate
        tdate = _d(tx.get('transaction_date'))
        calc = RoundUpService.calculate_roundup(amount, level)
        row = {
            'goal_id': goal['id'],
            'transaction_id': tid,
            'original_amount': calc['original_amount'],
            'rounded_amount': calc['rounded_amount'],
            'roundup_saved': calc['roundup_saved'],
            'merchant': tx.get('raw_text'),
            'transaction_date': tdate.isoformat() if tdate else None,
            'status': 'saved',
            'skip_reason': None,
        }
        month = tdate.strftime('%Y-%m') if tdate else None
        if fully_refunded(amount, refunded.get(tid)):
            row.update(status='skipped', skip_reason='refunded', roundup_saved=0,
                       rounded_amount=calc['original_amount'])
        elif in_pause(tdate, windows):
            row.update(status='skipped', skip_reason='paused', roundup_saved=0, rounded_amount=calc['original_amount'])
        elif calc['roundup_saved'] <= 0:
            row.update(status='skipped', skip_reason='exact_amount', roundup_saved=0)
        elif cap is not None and month:
            remaining = round(cap - month_saved.get(month, 0.0), 2)
            if remaining <= 0:
                row.update(status='skipped', skip_reason='monthly_cap', roundup_saved=0,
                           rounded_amount=calc['original_amount'])
            elif calc['roundup_saved'] > remaining:
                row.update(roundup_saved=remaining, rounded_amount=round(calc['original_amount'] + remaining, 2),
                           skip_reason='partially_capped')
        if row['status'] == 'saved' and month:
            month_saved[month] = round(month_saved.get(month, 0.0) + row['roundup_saved'], 2)
        rows.append(row)
    return rows


def transfer_block_reason(pending: float, goal: Dict, balance: Optional[Dict]) -> Optional[Dict]:
    """Pure: why a transfer of `pending` must not start now, or None."""
    if pending <= 0:
        return {'code': 'nothing_to_transfer', 'message': 'There are no round-ups waiting to be transferred.'}
    minimum = _num(goal.get('min_transfer_amount'))
    if minimum and pending < minimum:
        return {'code': 'below_minimum',
                'message': f'₹{pending:.2f} is below your minimum transfer of ₹{minimum:.2f}.'}
    floor = _num(goal.get('low_balance_threshold'))
    if floor is not None and balance is not None and balance.get('amount') is not None:
        if balance['amount'] - pending < floor:
            return {'code': 'low_balance',
                    'message': f"Transferring ₹{pending:.2f} would leave about ₹{balance['amount'] - pending:.2f}, "
                               f"below your ₹{floor:.2f} low-balance limit."}
    return None


def match_transfer(tx: Dict, transfers: List[Dict], savings_upi_id: Optional[str]) -> Optional[Dict]:
    """
    Pure: the transfer an imported debit most plausibly is.
    Returns {'transfer': ..., 'strong': bool}. Strong = paid to the goal's
    own UPI id AND exact amount within a few days; amount+date alone is a
    suggestion only.
    """
    if tx.get('direction') != 'debit':
        return None
    tdate = _d(tx.get('transaction_date'))
    if not tdate:
        return None
    upi = (savings_upi_id or '').strip().lower()
    to_savings = bool(upi) and (
        (tx.get('vpa') or '').lower() == upi or upi in (tx.get('description') or '').lower()
    )
    for t in transfers:
        if t.get('reconciled_transaction_id'):
            continue
        created = _d(t.get('created_at'))
        if not created or abs((tdate - created).days) > RECONCILE_WINDOW_DAYS:
            continue
        if abs((_num(tx.get('amount')) or 0) - (_num(t.get('amount')) or 0)) >= 0.01:
            continue
        return {'transfer': t, 'strong': to_savings}
    return None


class RoundUpService:
    """
    Handles round-up savings math, goal tracking and transfers.
    """

    PRESET_LEVELS = (10, 50, 100)
    VALID_LEVELS = list(PRESET_LEVELS)  # kept for older callers; any level in range is valid
    MIN_LEVEL = 5
    MAX_LEVEL = 1000
    LEVEL_ERROR = f'Round-up interval must be a whole number from ₹{MIN_LEVEL} to ₹{MAX_LEVEL}'
    LEVEL_MIGRATION_HINT = 'Run backend/migrations/004_flexible_roundup.sql in the Supabase SQL editor.'

    @staticmethod
    def is_valid_level(level) -> bool:
        """A round-up interval: a preset (10/50/100) or a custom whole rupee amount in range."""
        return (isinstance(level, int) and not isinstance(level, bool)
                and RoundUpService.MIN_LEVEL <= level <= RoundUpService.MAX_LEVEL)

    @staticmethod
    def _db_error(e: Exception) -> str:
        msg = str(e)
        if 'roundup_level' in msg:
            return RoundUpService.LEVEL_MIGRATION_HINT
        return MIGRATION_HINT if 'column' in msg else msg

    @staticmethod
    def calculate_roundup(amount: float, level: int = 10) -> Dict:
        """Round up amount to the next multiple of `level` (₹123 at ₹50 -> ₹150)."""
        if not RoundUpService.is_valid_level(level):
            level = 10
        rounded = ceil(round(amount, 2) / level) * level
        roundup_saved = rounded - amount
        return {
            'original_amount': round(amount, 2),
            'rounded_amount': round(float(rounded), 2),
            'roundup_saved': round(roundup_saved, 2),
            'level': level,
        }

    # --------------------------------------------------------
    # Goal
    # --------------------------------------------------------
    @staticmethod
    def get_or_create_goal(user_id: str) -> Optional[Dict]:
        """Get user's active savings goal."""
        try:
            response = supabase.table('savings_goals')\
                .select('*')\
                .eq('user_id', user_id)\
                .eq('is_active', True)\
                .maybe_single()\
                .execute()
            return response.data if response else None
        except Exception as e:
            print(f"Get goal error: {e}")
            return None

    @staticmethod
    def _archive_active(user_id: str) -> List[str]:
        """Deactivate (never delete) the active goal so its history stays."""
        active = supabase.table('savings_goals').select('id').eq('user_id', user_id) \
            .eq('is_active', True).execute().data or []
        ids = [g['id'] for g in active]
        if ids:
            # An open transfer belongs to the goal being archived: cancel it so
            # its round-ups move to the next goal's transfer.
            pending = supabase.table('savings_transfers').select('id').eq('user_id', user_id) \
                .eq('status', 'pending').execute().data or []
            for t in pending:
                supabase.rpc('cancel_savings_transfer', {'p_user_id': user_id, 'p_transfer_id': t['id']}).execute()
            supabase.table('savings_goals').update({
                'is_active': False,
                'archived_at': datetime.now().isoformat(),
                'updated_at': datetime.now().isoformat(),
            }).in_('id', ids).eq('user_id', user_id).execute()
        return ids

    @staticmethod
    def create_goal(
        user_id: str,
        goal_name: str,
        goal_amount: float,
        roundup_level: int = 10,
        target_date: Optional[str] = None,
        icon: str = '🎯',
        savings_upi_id: Optional[str] = None,
        savings_upi_name: str = 'My Savings',
        settings: Optional[Dict] = None,
    ) -> Dict:
        """Start a new goal. The previous goal is archived (kept), not deleted."""
        archived: List[str] = []
        try:
            archived = RoundUpService._archive_active(user_id)
            row = {
                'user_id': user_id,
                'goal_name': goal_name,
                'goal_amount': goal_amount,
                'current_amount': 0,
                'roundup_level': roundup_level,
                'is_active': True,
                'target_date': target_date,
                'icon': icon,
                'savings_upi_id': savings_upi_id,
                'savings_upi_name': savings_upi_name,
            }
            row.update({k: v for k, v in (settings or {}).items() if v is not None})
            response = supabase.table('savings_goals').insert(row).execute()
            return {'success': True, 'goal': response.data[0], 'archived_goals': len(archived)}
        except Exception as e:
            # Don't leave the user without a goal if the insert failed
            if archived:
                try:
                    supabase.table('savings_goals').update({'is_active': True, 'archived_at': None}) \
                        .eq('id', archived[0]).eq('user_id', user_id).execute()
                except Exception:
                    pass
            msg = str(e)
            if 'archived_at' in msg or 'savings_transfers' in msg or 'cancel_savings_transfer' in msg:
                msg = MIGRATION_HINT
            elif 'roundup_level' in msg:
                msg = RoundUpService.LEVEL_MIGRATION_HINT
            return {'success': False, 'error': msg}

    SETTING_FIELDS = ('min_transfer_amount', 'max_monthly_roundup', 'low_balance_threshold',
                      'reminder_enabled', 'reminder_weekday')

    @staticmethod
    def validate_settings(current: Dict, changes: Dict) -> Optional[str]:
        merged = {**current, **changes}
        for k in ('min_transfer_amount', 'max_monthly_roundup', 'low_balance_threshold'):
            v = merged.get(k)
            if v is not None and (_num(v) is None or _num(v) < 0):
                return f'{k} must be zero or more'
        wd = merged.get('reminder_weekday')
        if wd is not None and not (0 <= int(wd) <= 6):
            return 'reminder_weekday must be 0 (Mon) to 6 (Sun)'
        if merged.get('reminder_enabled') and wd is None:
            return 'Pick a weekday for the weekly reminder'
        mn, cap = _num(merged.get('min_transfer_amount')), _num(merged.get('max_monthly_roundup'))
        if mn is not None and cap is not None and cap < mn:
            return 'Monthly round-up limit must be at least the minimum transfer amount'
        return None

    @staticmethod
    def update_goal_settings(
        user_id: str,
        roundup_level: Optional[int] = None,
        goal_amount: Optional[float] = None,
        goal_name: Optional[str] = None,
        savings_upi_id: Optional[str] = None,
        savings_upi_name: Optional[str] = None,
        settings: Optional[Dict] = None,
        icon: Optional[str] = None,
    ) -> Dict:
        """Update the active goal. `settings` holds explicit values (None clears)."""
        goal = RoundUpService.get_or_create_goal(user_id)
        if not goal:
            return {'success': False, 'error': 'No active goal'}
        settings = {k: v for k, v in (settings or {}).items() if k in RoundUpService.SETTING_FIELDS}
        err = RoundUpService.validate_settings(goal, settings)
        if err:
            return {'success': False, 'error': err}
        try:
            updates = {'updated_at': datetime.now().isoformat(), **settings}
            # Applies to transactions not yet rounded up; recorded round-ups keep their amounts.
            if roundup_level is not None and RoundUpService.is_valid_level(roundup_level):
                updates['roundup_level'] = roundup_level
            if goal_amount:
                updates['goal_amount'] = goal_amount
            if goal_name:
                updates['goal_name'] = goal_name
            if icon:
                updates['icon'] = icon
            if savings_upi_id is not None:
                updates['savings_upi_id'] = savings_upi_id
            if savings_upi_name is not None:
                updates['savings_upi_name'] = savings_upi_name

            supabase.table('savings_goals')\
                .update(updates)\
                .eq('id', goal['id'])\
                .eq('user_id', user_id)\
                .execute()
            return {'success': True}
        except Exception as e:
            print(f"Update settings error: {e}")
            return {'success': False, 'error': RoundUpService._db_error(e)}

    @staticmethod
    def set_paused(user_id: str, paused: bool) -> Dict:
        """Pause / resume round-ups. Transactions dated inside a pause are skipped."""
        goal = RoundUpService.get_or_create_goal(user_id)
        if not goal:
            return {'success': False, 'error': 'No active goal'}
        if bool(goal.get('is_paused')) == paused:
            return {'success': True, 'is_paused': paused}  # idempotent
        today = date.today().isoformat()
        windows = list(goal.get('pause_windows') or [])
        if paused:
            windows.append({'from': today, 'to': None})
        else:
            for w in windows:
                if w.get('to') is None:
                    w['to'] = today
        try:
            supabase.table('savings_goals').update({
                'is_paused': paused, 'pause_windows': windows, 'updated_at': datetime.now().isoformat(),
            }).eq('id', goal['id']).eq('user_id', user_id).execute()
            return {'success': True, 'is_paused': paused}
        except Exception as e:
            return {'success': False, 'error': MIGRATION_HINT if 'column' in str(e) else str(e)}

    # --------------------------------------------------------
    # Round-ups
    # --------------------------------------------------------
    @staticmethod
    def _roundup_rows(user_id: str, columns: str, saved_only: bool = False,
                      unsent_only: bool = False) -> List[Dict]:
        """Every round-up row for the user, paged past PostgREST's 1000-row limit."""
        rows, offset = [], 0
        while True:
            q = supabase.table('roundups').select(columns).eq('user_id', user_id)
            if saved_only:
                q = q.eq('status', 'saved')
            if unsent_only:
                q = q.is_('transfer_id', 'null')
            batch = q.order('id').range(offset, offset + 999).execute().data or []
            rows.extend(batch)
            if len(batch) < 1000:
                return rows
            offset += 1000

    @staticmethod
    def _month_saved(user_id: str, months: Optional[Set[str]] = None) -> Dict[str, float]:
        """{'YYYY-MM': saved} from recorded round-ups (by transaction month)."""
        out: Dict[str, float] = {}
        for r in RoundUpService._roundup_rows(user_id, 'roundup_saved, transaction_date, created_at',
                                              saved_only=True):
            day = _d(r.get('transaction_date')) or _d(r.get('created_at'))
            if not day:
                continue
            m = day.strftime('%Y-%m')
            if months is None or m in months:
                out[m] = round(out.get(m, 0.0) + (_num(r.get('roundup_saved')) or 0), 2)
        return out

    @staticmethod
    def _insert_roundups(user_id: str, rows: List[Dict]) -> int:
        if not rows:
            return 0
        payload = [{**r, 'user_id': user_id} for r in rows]
        with_tx = [r for r in payload if r.get('transaction_id')]
        without = [r for r in payload if not r.get('transaction_id')]
        if with_tx:
            # Unique (user_id, transaction_id): a concurrent run can never double count.
            supabase.table('roundups').upsert(
                with_tx, on_conflict='user_id,transaction_id', ignore_duplicates=True,
            ).execute()
        if without:
            supabase.table('roundups').insert(without).execute()
        return len(payload)

    @staticmethod
    def record_roundup(
        user_id: str,
        amount: float,
        merchant: Optional[str] = None,
        transaction_id: Optional[str] = None,
        transaction_date: Optional[str] = None,
    ) -> Dict:
        """Record a round-up for one transaction (receipt scan / manual)."""
        goal = RoundUpService.get_or_create_goal(user_id)
        if not goal:
            return {'success': False, 'error': 'No active goal'}
        if not amount or amount <= 0:
            return {'success': False, 'error': 'Amount must be positive'}
        tdate = _d(transaction_date) or date.today()
        try:
            if transaction_id:
                done = supabase.table('roundups').select('id, roundup_saved, status') \
                    .eq('user_id', user_id).eq('transaction_id', transaction_id).execute().data or []
                if done:
                    return {'success': True, 'saved': 0, 'duplicate': True,
                            'message': 'This transaction was already rounded up'}
            month = tdate.strftime('%Y-%m')
            month_saved = RoundUpService._month_saved(user_id, {month})
            rows = plan_roundups(
                [{'id': transaction_id or '__manual__', 'amount': amount, 'raw_text': merchant,
                  'transaction_date': tdate.isoformat(), 'direction': 'debit'}],
                goal, set(), set(), month_saved,
            )
            if not rows:
                return {'success': True, 'saved': 0, 'message': 'Not eligible for a round-up'}
            row = rows[0]
            if not transaction_id:
                row['transaction_id'] = None
            RoundUpService._insert_roundups(user_id, [row])
            if row['status'] != 'saved':
                return {'success': True, 'saved': 0, 'skipped': row['skip_reason'],
                        'message': {'paused': 'Round-ups are paused',
                                    'monthly_cap': 'Monthly round-up limit reached',
                                    'exact_amount': 'Amount already at level'}.get(row['skip_reason'], 'Skipped')}
            return {
                'success': True,
                'saved': row['roundup_saved'],
                'capped': row.get('skip_reason') == 'partially_capped',
                'goal_amount': goal['goal_amount'],
            }
        except Exception as e:
            return {'success': False, 'error': MIGRATION_HINT if 'column' in str(e) else str(e)}

    TX_COLUMNS = 'id, amount, raw_text, merchant_key, direction, transaction_date, duplicate_of, review_status'
    TX_COLUMNS_LEGACY = 'id, amount, raw_text, merchant_key, direction, transaction_date'

    @staticmethod
    def _load_debits(user_id: str) -> List[Dict]:
        def fetch(columns):
            rows, offset = [], 0
            while True:
                batch = supabase.table('raw_transactions').select(columns) \
                    .eq('user_id', user_id).eq('direction', 'debit').gt('amount', 0) \
                    .order('transaction_date').range(offset, offset + 999).execute().data or []
                rows.extend(batch)
                if len(batch) < 1000:
                    return rows
                offset += 1000
        try:
            return fetch(RoundUpService.TX_COLUMNS)
        except Exception:
            return fetch(RoundUpService.TX_COLUMNS_LEGACY)

    @staticmethod
    def _load_refunds(user_id: str) -> Dict[str, float]:
        """{purchase_id: refunded} from credits linked to a purchase. Empty before migration 002."""
        try:
            rows, offset = [], 0
            while True:
                batch = supabase.table('raw_transactions').select('id, amount, direction, refund_of') \
                    .eq('user_id', user_id).eq('direction', 'credit').not_.is_('refund_of', 'null') \
                    .order('id').range(offset, offset + 999).execute().data or []
                rows.extend(batch)
                if len(batch) < 1000:
                    break
                offset += 1000
            return refunded_totals(rows)
        except Exception as e:
            print(f"Refund lookup skipped: {e}")
            return {}

    @staticmethod
    def _reverse_refunded(user_id: str, existing: List[Dict], refunded: Dict[str, float]) -> int:
        """Zero out unsent round-ups whose purchase was fully refunded. Returns how many."""
        ids = refund_reversals(existing, refunded)
        if not ids:
            return 0
        by_id = {r['id']: r for r in existing}
        for rid in ids:
            original = _num(by_id[rid].get('original_amount')) or 0
            # transfer_id must still be null: never touch money already reserved.
            supabase.table('roundups').update({
                'status': 'skipped', 'skip_reason': 'refunded',
                'roundup_saved': 0, 'rounded_amount': round(original, 2),
            }).eq('id', rid).eq('user_id', user_id).is_('transfer_id', 'null').execute()
            by_id[rid].update(status='skipped', skip_reason='refunded', roundup_saved=0)
        return len(ids)

    @staticmethod
    def process_all_transactions(user_id: str) -> Dict:
        """
        Round up every eligible debit not yet processed at the goal's current
        interval, and reverse unsent round-ups of fully refunded purchases.
        Safe to run repeatedly.
        """
        goal = RoundUpService.get_or_create_goal(user_id)
        if not goal:
            return {'success': False, 'error': 'No active goal'}

        try:
            from backend.services.budget_coach import BudgetCoach
            transactions = RoundUpService._load_debits(user_id)
            existing = RoundUpService._roundup_rows(
                user_id, 'id, transaction_id, status, transfer_id, original_amount')
            processed = {r['transaction_id'] for r in existing if r.get('transaction_id')}
            excluded = BudgetCoach.savings_transfer_ids(user_id)
            refunded = RoundUpService._load_refunds(user_id)

            # Reverse first so the freed monthly-cap headroom is available to new round-ups.
            reversed_count = RoundUpService._reverse_refunded(user_id, existing, refunded)

            rows = plan_roundups(transactions, goal, processed, excluded,
                                 RoundUpService._month_saved(user_id), refunded)
            for i in range(0, len(rows), 500):
                RoundUpService._insert_roundups(user_id, rows[i:i + 500])

            saved = [r for r in rows if r['status'] == 'saved']
            skipped: Dict[str, int] = {}
            for r in rows:
                if r['status'] == 'skipped':
                    skipped[r['skip_reason']] = skipped.get(r['skip_reason'], 0) + 1
            return {
                'success': True,
                'transactions_processed': len(saved),
                'total_saved': round(sum(r['roundup_saved'] for r in saved), 2),
                'skipped': skipped,
                'reversed': reversed_count,
                'roundup_level': goal.get('roundup_level') or 10,
            }
        except Exception as e:
            return {'success': False, 'error': MIGRATION_HINT if 'column' in str(e) else str(e)}

    # --------------------------------------------------------
    # Transfers
    # --------------------------------------------------------
    @staticmethod
    def _rpc_row(resp) -> Optional[Dict]:
        data = getattr(resp, 'data', None)
        if isinstance(data, list):
            return data[0] if data else None
        return data

    @staticmethod
    def _rpc_error(e: Exception) -> str:
        msg = str(e)
        for code, text in (
            ('nothing_to_transfer', 'There are no round-ups waiting to be transferred.'),
            ('no_active_goal', 'No active goal'),
            ('transfer_not_found', 'Transfer not found'),
            ('transfer_not_pending', 'This transfer was already cancelled'),
        ):
            if code in msg:
                return text
        if 'function' in msg and 'does not exist' in msg or 'PGRST202' in msg:
            return MIGRATION_HINT
        return msg

    @staticmethod
    def _unsent_total(user_id: str) -> float:
        rows = RoundUpService._roundup_rows(user_id, 'roundup_saved', saved_only=True, unsent_only=True)
        return round(sum(_num(r.get('roundup_saved')) or 0 for r in rows), 2)

    @staticmethod
    def _open_transfer(user_id: str) -> Optional[Dict]:
        rows = supabase.table('savings_transfers').select('*').eq('user_id', user_id) \
            .eq('status', 'pending').execute().data or []
        return rows[0] if rows else None

    @staticmethod
    def initiate_transfer(user_id: str) -> Dict:
        """
        Reserve the waiting round-ups for one transfer. Returns the existing
        open transfer if there is one (never two at a time).
        """
        goal = RoundUpService.get_or_create_goal(user_id)
        if not goal:
            return {'success': False, 'error': 'No active goal', 'code': 'no_goal'}
        try:
            open_t = RoundUpService._open_transfer(user_id)
            if open_t:
                return {'success': True, 'transfer': open_t, 'existing': True}

            from backend.services.budget_coach import BudgetCoach
            pending = RoundUpService._unsent_total(user_id)
            balance = BudgetCoach.get_available_balance(user_id) if goal.get('low_balance_threshold') is not None else None
            block = transfer_block_reason(pending, goal, balance)
            if block:
                return {'success': False, 'error': block['message'], 'code': block['code']}

            resp = supabase.rpc('initiate_savings_transfer', {'p_user_id': user_id, 'p_goal_id': goal['id']}).execute()
            transfer = RoundUpService._rpc_row(resp)
            if goal.get('low_balance_threshold') is None:
                balance_check = 'not_configured'
            else:
                balance_check = 'unknown' if balance is None else ('stale' if balance.get('stale') else 'ok')
            return {'success': True, 'transfer': transfer, 'existing': False, 'balance_check': balance_check}
        except Exception as e:
            return {'success': False, 'error': RoundUpService._rpc_error(e)}

    @staticmethod
    def confirm_transfer(user_id: str, transfer_id: str, reconciled_transaction_id: Optional[str] = None) -> Dict:
        """The user (or a matching bank transaction) confirms the money moved. Idempotent."""
        try:
            resp = supabase.rpc('confirm_savings_transfer', {
                'p_user_id': user_id, 'p_transfer_id': transfer_id,
                'p_reconciled_transaction_id': reconciled_transaction_id,
            }).execute()
            t = RoundUpService._rpc_row(resp)
            return {'success': True, 'transfer': t, 'swept_amount': round(_num((t or {}).get('amount')) or 0, 2)}
        except Exception as e:
            return {'success': False, 'error': RoundUpService._rpc_error(e)}

    @staticmethod
    def cancel_transfer(user_id: str, transfer_id: str) -> Dict:
        """The transfer didn't happen — release its round-ups back to pending."""
        try:
            resp = supabase.rpc('cancel_savings_transfer', {'p_user_id': user_id, 'p_transfer_id': transfer_id}).execute()
            return {'success': True, 'transfer': RoundUpService._rpc_row(resp)}
        except Exception as e:
            return {'success': False, 'error': RoundUpService._rpc_error(e)}

    @staticmethod
    def sweep_pending(user_id: str) -> Dict:
        """
        Legacy one-step "I've transferred it" (older app versions). The money
        already moved, so thresholds don't apply: reserve + confirm at once.
        """
        goal = RoundUpService.get_or_create_goal(user_id)
        if not goal:
            return {'success': False, 'error': 'No active goal'}
        try:
            open_t = RoundUpService._open_transfer(user_id)
            if not open_t:
                if RoundUpService._unsent_total(user_id) <= 0:
                    return {'success': True, 'swept_amount': 0}
                open_t = RoundUpService._rpc_row(supabase.rpc(
                    'initiate_savings_transfer', {'p_user_id': user_id, 'p_goal_id': goal['id']}).execute())
            return RoundUpService.confirm_transfer(user_id, open_t['id'])
        except Exception as e:
            return {'success': False, 'error': RoundUpService._rpc_error(e)}

    @staticmethod
    def reconcile_imported(user_id: str, txns: List[Dict]) -> Dict:
        """
        Match newly imported debits to recent transfers. A debit paid to the
        goal's own UPI id for the exact amount confirms a pending transfer
        (or reconciles a confirmed one); an amount-only match is only stored
        as a suggestion for the user.
        """
        debits = [t for t in txns if t.get('direction') == 'debit' and t.get('id')]
        if not debits:
            return {'reconciled': 0, 'suggested': 0}
        goal = RoundUpService.get_or_create_goal(user_id)
        if not goal:
            return {'reconciled': 0, 'suggested': 0}
        since = (date.today() - timedelta(days=60)).isoformat()
        transfers = supabase.table('savings_transfers').select('*').eq('user_id', user_id) \
            .in_('status', ['pending', 'confirmed']).gte('created_at', since) \
            .is_('reconciled_transaction_id', 'null').execute().data or []
        reconciled = suggested = 0
        for tx in debits:
            hit = match_transfer(tx, transfers, goal.get('savings_upi_id'))
            if not hit:
                continue
            t = hit['transfer']
            if hit['strong']:
                if t['status'] == 'pending':
                    RoundUpService.confirm_transfer(user_id, t['id'], tx['id'])
                else:
                    supabase.table('savings_transfers').update({'reconciled_transaction_id': tx['id']}) \
                        .eq('id', t['id']).eq('user_id', user_id).execute()
                t['reconciled_transaction_id'] = tx['id']
                reconciled += 1
            elif t['status'] == 'pending' and not t.get('suggested_transaction_id'):
                supabase.table('savings_transfers').update({'suggested_transaction_id': tx['id']}) \
                    .eq('id', t['id']).eq('user_id', user_id).execute()
                t['suggested_transaction_id'] = tx['id']
                suggested += 1
        return {'reconciled': reconciled, 'suggested': suggested}

    # --------------------------------------------------------
    # Reads
    # --------------------------------------------------------
    @staticmethod
    def _pending_transfer(user_id: str, goal: Dict, roundups: List[Dict]) -> float:
        """Saved round-ups not yet in a confirmed transfer (kept for compatibility)."""
        return round(sum(_num(r.get('roundup_saved')) or 0 for r in roundups
                         if r.get('status', 'saved') == 'saved' and not r.get('_confirmed')), 2)

    @staticmethod
    def get_summary(user_id: str) -> Dict:
        """Get complete savings summary."""
        goal = RoundUpService.get_or_create_goal(user_id)

        if not goal:
            return {'has_goal': False, 'message': 'No active savings goal'}

        try:
            all_roundups = RoundUpService._roundup_rows(
                user_id, 'roundup_saved, created_at, transaction_date, status, transfer_id')
            try:
                transfers = supabase.table('savings_transfers').select('*').eq('user_id', user_id) \
                    .order('created_at', desc=True).execute().data or []
            except Exception:
                transfers = []

            confirmed_ids = {t['id'] for t in transfers if t['status'] == 'confirmed'}
            open_transfer = next((t for t in transfers if t['status'] == 'pending'), None)
            for r in all_roundups:
                r['_confirmed'] = r.get('transfer_id') in confirmed_ids

            saved = [r for r in all_roundups if r.get('status', 'saved') == 'saved']
            today = date.today()
            this_month = today.strftime('%Y-%m')

            def month_of(r):
                d = _d(r.get('transaction_date')) or _d(r.get('created_at'))
                return d.strftime('%Y-%m') if d else None

            month_rows = [r for r in saved if month_of(r) == this_month]
            month_total = round(sum(_num(r['roundup_saved']) or 0 for r in month_rows), 2)
            all_time_total = round(sum(_num(r['roundup_saved']) or 0 for r in saved), 2)
            pending_transfer = RoundUpService._pending_transfer(user_id, goal, saved)
            already_transferred = round(sum(_num(t['amount']) or 0 for t in transfers if t['status'] == 'confirmed'), 2)

            current = _num(goal.get('current_amount')) or 0
            target = _num(goal.get('goal_amount')) or 0
            progress = (current / target * 100) if target > 0 else 0
            remaining = max(0.0, target - current)

            estimated_months = None
            if month_total > 0 and remaining > 0:
                estimated_months = ceil(remaining / month_total)

            cap = _num(goal.get('max_monthly_roundup'))
            minimum = _num(goal.get('min_transfer_amount'))
            unsent = round(sum(_num(r['roundup_saved']) or 0 for r in saved if not r.get('transfer_id')), 2)
            transfer_ready = bool(open_transfer) or (unsent > 0 and (minimum is None or unsent >= minimum))

            return {
                'has_goal': True,
                'goal': {
                    'id': goal['id'],
                    'name': goal['goal_name'],
                    'icon': goal.get('icon', '🎯'),
                    'target': target,
                    'current': round(current, 2),
                    'remaining': round(remaining, 2),
                    'progress_percent': round(progress, 1),
                    'roundup_level': goal['roundup_level'],
                    'target_date': goal.get('target_date'),
                    'estimated_months_to_complete': estimated_months,
                    'savings_upi_id': goal.get('savings_upi_id'),
                    'savings_upi_name': goal.get('savings_upi_name') or 'My Savings',
                },
                'settings': {
                    'is_paused': bool(goal.get('is_paused')),
                    'min_transfer_amount': minimum,
                    'max_monthly_roundup': cap,
                    'low_balance_threshold': _num(goal.get('low_balance_threshold')),
                    'reminder_enabled': bool(goal.get('reminder_enabled')),
                    'reminder_weekday': goal.get('reminder_weekday'),
                },
                'this_month': {
                    'total_saved': month_total,
                    'roundup_count': len(month_rows),
                    'avg_per_roundup': round(month_total / len(month_rows), 2) if month_rows else 0,
                    'cap_remaining': round(max(0.0, cap - month_total), 2) if cap is not None else None,
                },
                'all_time': {
                    'total_saved': all_time_total,
                    'roundup_count': len(saved),
                },
                'pending_transfer': pending_transfer,
                'already_transferred': already_transferred,
                'open_transfer': open_transfer,
                'transfer_ready': transfer_ready and not goal.get('is_paused'),
                'is_paused': bool(goal.get('is_paused')),
            }
        except Exception as e:
            return {'has_goal': True, 'error': str(e)}

    @staticmethod
    def get_recent_roundups(user_id: str, limit: int = 20) -> List[Dict]:
        """Get recent round-up history (saved and skipped)."""
        try:
            response = supabase.table('roundups')\
                .select('*')\
                .eq('user_id', user_id)\
                .order('created_at', desc=True)\
                .limit(limit)\
                .execute()
            return response.data or []
        except Exception as e:
            print(f"Get roundups error: {e}")
            return []

    @staticmethod
    def get_transfers(user_id: str, limit: int = 20) -> List[Dict]:
        try:
            return supabase.table('savings_transfers').select('*').eq('user_id', user_id) \
                .order('created_at', desc=True).limit(limit).execute().data or []
        except Exception as e:
            print(f"Get transfers error: {e}")
            return []

    @staticmethod
    def delete_goal(user_id: str) -> bool:
        """Remove the active goal from view. It is archived, so history is kept."""
        try:
            RoundUpService._archive_active(user_id)
            return True
        except Exception as e:
            print(f"Archive goal error: {e}")
            return False
