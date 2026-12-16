"""
Financial Goals Planner — many savings goals per user, each with a target
amount and deadline, the monthly saving it needs, progress tracking and
adjustment suggestions when the plan stops being realistic.

Money model
  saved = initial_amount
        + Σ goal_contributions (what the user logged; negative = withdrawal)
        + confirmed round-up transfers of the LINKED round-up goal made after
          this goal was created (read-only — the round-up feature is untouched)

The round-up goal (savings_goals, one active per user) is a separate,
existing feature; a planner goal can link to it so those transfers count,
once. All arithmetic is Decimal; suggestions are never applied
automatically — the user applies one explicitly (PATCH /goals/{id}).
"""

import uuid
from calendar import monthrange
from datetime import date, datetime, timedelta
from decimal import Decimal, ROUND_CEILING, ROUND_UP
from statistics import median
from typing import Dict, List, Optional, Set

from dateutil.relativedelta import relativedelta

from backend.services.intelligence_common import (
    DISCRETIONARY, MIGRATION_HINT, SchemaMissing, add_months, amt, category_pace, db, dec, fmt_inr,
    is_income_credit, is_schema_missing, load_profile, load_transactions, money, month_key, now_iso,
    to_date,
)

DAYS_PER_MONTH = Decimal('30.436875')   # mean Gregorian month
PACE_WINDOW_DAYS = 90
MIN_PACE_DAYS = 30
CAPACITY_MONTHS = 3
ACTIVE = ('active', 'paused')


class GoalNotFound(Exception):
    pass


class GoalError(Exception):
    pass


# ------------------------------------------------------------
# Pure calculations
# ------------------------------------------------------------

def months_remaining(today: date, target_date: date) -> int:
    """
    Whole saving months left until the deadline; a partial month counts as
    one. 0 once the deadline has passed. 8 Dec -> 8 Oct next year = 10.
    """
    if target_date <= today:
        return 0
    rd = relativedelta(target_date, today)
    months = rd.years * 12 + rd.months + (1 if rd.days > 0 else 0)
    return max(1, months)


def required_monthly(remaining: Decimal, months: int) -> Optional[Decimal]:
    """Monthly amount that reaches the target on time, rounded UP to the paisa."""
    if remaining <= 0:
        return Decimal('0')
    if months <= 0:
        return None  # overdue: no monthly figure reaches a past date
    return (remaining / Decimal(months)).quantize(Decimal('0.01'), rounding=ROUND_UP)


def months_to_reach(remaining: Decimal, monthly: Decimal) -> Optional[int]:
    if remaining <= 0:
        return 0
    if monthly is None or monthly <= 0:
        return None
    return int((remaining / monthly).to_integral_value(rounding=ROUND_CEILING))


def linked_roundup_total(goal: Dict, transfers: List[Dict]) -> Decimal:
    """Confirmed transfers of the linked round-up goal made on/after this goal's creation."""
    linked = goal.get('linked_roundup_goal_id')
    if not linked:
        return Decimal('0')
    since = to_date(goal.get('created_at')) or to_date(goal.get('start_date')) or date.min
    total = Decimal('0')
    for t in transfers:
        if t.get('goal_id') != linked or t.get('status') != 'confirmed':
            continue
        when = to_date(t.get('confirmed_at')) or to_date(t.get('created_at'))
        if when and when >= since:
            total += dec(t.get('amount'))
    return total


def goal_progress(goal: Dict, contributions: List[Dict], transfers: List[Dict], today: date) -> Dict:
    target = dec(goal.get('target_amount'))
    initial = dec(goal.get('initial_amount'))
    own = [c for c in contributions if c.get('goal_id') == goal.get('id')]
    contributed = sum((dec(c.get('amount')) for c in own), Decimal('0'))
    roundups = linked_roundup_total(goal, transfers)
    saved = max(Decimal('0'), initial + contributed + roundups)
    remaining = max(Decimal('0'), target - saved)

    start = to_date(goal.get('start_date')) or to_date(goal.get('created_at')) or today
    deadline = to_date(goal.get('target_date')) or today
    months_left = months_remaining(today, deadline)
    req = required_monthly(remaining, months_left)

    # Linear plan from the starting amount to the target.
    total_days = max(1, (deadline - start).days)
    elapsed = min(max(0, (today - start).days), total_days)
    expected_now = initial + (target - initial) * Decimal(elapsed) / Decimal(total_days)

    # Actual pace: money added over the last 90 days (or since start).
    window_start = max(start, today - timedelta(days=PACE_WINDOW_DAYS))
    pace_days = (today - window_start).days
    pace = None
    if pace_days >= MIN_PACE_DAYS:
        added = sum((dec(c.get('amount')) for c in own
                     if (to_date(c.get('contributed_on')) or date.min) >= window_start), Decimal('0'))
        added += sum((dec(t.get('amount')) for t in transfers
                      if t.get('goal_id') == goal.get('linked_roundup_goal_id') and t.get('status') == 'confirmed'
                      and (to_date(t.get('confirmed_at')) or date.min) >= max(window_start, to_date(goal.get('created_at')) or date.min)),
                     Decimal('0'))
        pace = added / (Decimal(pace_days) / DAYS_PER_MONTH)

    projected = None
    if remaining > 0 and pace and pace > 0:
        n = months_to_reach(remaining, pace)
        projected = add_months(today, n).isoformat() if n is not None else None

    slack = (req or Decimal('0')) / 2
    if saved >= target:
        status = 'achieved'
    elif today > deadline:
        status = 'overdue'
    elif saved + slack < expected_now:
        status = 'behind'
    elif saved >= expected_now + max(slack, target * Decimal('0.05')):
        status = 'ahead'
    else:
        status = 'on_track'

    return {
        'saved': money(saved),
        'saved_breakdown': {'initial': money(initial), 'contributions': money(contributed),
                            'linked_roundups': money(roundups)},
        'target': money(target),
        'remaining': money(remaining),
        'percent': float(min(Decimal('100'), saved / target * 100).quantize(Decimal('0.1'))) if target > 0 else 0.0,
        'months_left': months_left,
        'days_left': max(0, (deadline - today).days),
        'required_monthly': money(req) if req is not None else None,
        'expected_by_now': money(expected_now),
        'pace_monthly': money(pace) if pace is not None else None,
        'projected_completion': projected,
        'status': status,
        'kind': 'actual',
        'note': ('Required monthly saving is a plan figure; projected completion is a prediction '
                 'from your recent pace.'),
    }


def savings_capacity(rows: List[Dict], excluded_ids: Set[str], today: date,
                     profile_income: Optional[float] = None) -> Optional[Dict]:
    """
    What the user typically has left each month: median of (income − spending)
    over the last 3 full months that have data. None with < 2 such months.
    """
    from backend.services.budget_coach import counted_debit

    months = []
    for i in range(1, CAPACITY_MONTHS + 1):
        start = today.replace(day=1) - relativedelta(months=i)
        end = start.replace(day=monthrange(start.year, start.month)[1])
        in_month = [r for r in rows if (d := to_date(r.get('transaction_date'))) and start <= d <= end]
        if not in_month:
            continue
        income = sum(amt(r) for r in in_month if is_income_credit(r))
        spend = sum(amt(r) for r in in_month if counted_debit(r, excluded_ids))
        basis = 'transactions'
        if income <= 0 and profile_income:
            income, basis = float(profile_income), 'profile_income'
        if income <= 0:
            continue
        months.append({'month': month_key(start), 'income': round(income, 2), 'spending': round(spend, 2),
                       'surplus': round(income - spend, 2), 'basis': basis})
    if len(months) < 2:
        return None
    return {
        'monthly': round(median(m['surplus'] for m in months), 2),
        'months': months,
        'kind': 'predicted',
        'note': 'Typical monthly surplus (income minus spending). Money moved to your own savings '
                'accounts may appear as spending, so this can understate what you can save.',
    }


def allocate_capacity(goals: List[Dict], capacity: Optional[float]) -> Dict[str, Optional[float]]:
    """
    Share the monthly surplus between active goals by priority (1 = highest),
    then age. Returns {goal_id: capacity left for that goal}.
    """
    out: Dict[str, Optional[float]] = {}
    if capacity is None:
        return {g['id']: None for g in goals}
    left = Decimal(str(max(0.0, capacity)))
    for g in sorted(goals, key=lambda g: (g.get('priority') or 3, str(g.get('created_at') or ''))):
        out[g['id']] = money(left)
        need = dec(g['progress'].get('required_monthly') or 0)
        left = max(Decimal('0'), left - need)
    return out


def suggest_adjustments(goal: Dict, progress: Dict, capacity_for_goal: Optional[float],
                        pace_info: Dict, today: date) -> Dict:
    """
    Suggestions when the plan is unrealistic (needs more than the user can
    set aside, behind schedule, or overdue). Never applied automatically.
    """
    remaining = dec(progress['remaining'])
    req = dec(progress['required_monthly']) if progress['required_monthly'] is not None else None
    pace = dec(progress['pace_monthly']) if progress['pace_monthly'] is not None else None
    cap = dec(capacity_for_goal) if capacity_for_goal is not None else None

    reasons = []
    if progress['status'] == 'overdue':
        reasons.append('The deadline has passed before the target was reached.')
    if progress['status'] == 'behind':
        reasons.append(f"You're behind plan: {fmt_inr(progress['saved'])} saved vs "
                       f"{fmt_inr(progress['expected_by_now'])} expected by now.")
    if req is not None and cap is not None and req > cap:
        reasons.append(f"It needs {fmt_inr(req)}/month but your typical surplus leaves about "
                       f"{fmt_inr(cap)}/month for this goal.")
    realistic = not reasons
    if remaining <= 0:
        return {'realistic': True, 'reasons': [], 'suggestions': []}

    # What the user can sustainably put in: the smaller of capacity and pace
    # when both are known (pace = what really happened, capacity = what's possible).
    candidates = [v for v in (cap, pace) if v is not None and v > 0]
    sustainable = min(candidates) if candidates else None

    suggestions = []
    if not realistic and sustainable:
        n = months_to_reach(remaining, sustainable)
        new_date = add_months(today, n)
        suggestions.append({
            'type': 'extend_deadline', 'kind': 'suggestion',
            'title': f"Move the deadline to {new_date.strftime('%b %Y')}",
            'detail': f"At about {fmt_inr(sustainable)}/month you'd reach {fmt_inr(progress['target'])} "
                      f"in {n} month(s).",
            'apply': {'target_date': new_date.isoformat()},
        })
    if not realistic and progress['months_left'] > 0 and req is not None:
        gap = req - (pace or Decimal('0'))
        feasible = cap is None or req <= cap
        suggestions.append({
            'type': 'increase_monthly', 'kind': 'suggestion',
            'title': f"Save {fmt_inr(req)}/month to stay on the current deadline",
            'detail': (f"That's {fmt_inr(gap)} more than your recent pace." if pace is not None and gap > 0
                       else "That's the amount needed from now on.")
                      + ('' if feasible else ' This is more than your typical monthly surplus.'),
            'feasible': feasible,
            'monthly_amount': money(req),
        })
    if not realistic and sustainable and progress['months_left'] > 0:
        reachable = dec(progress['saved']) + sustainable * progress['months_left']
        if reachable < dec(progress['target']):
            suggestions.append({
                'type': 'reduce_target', 'kind': 'suggestion',
                'title': f"Lower the target to {fmt_inr(reachable)}",
                'detail': f"That's what about {fmt_inr(sustainable)}/month adds up to by "
                          f"{goal.get('target_date')}.",
                'apply': {'target_amount': money(reachable)},
            })
    if not realistic:
        base = sustainable or Decimal('0')
        for cut in pace_info.get('category_cuts', [])[:2]:
            extra = dec(cut['amount'])
            n_before = months_to_reach(remaining, base) if base > 0 else None
            n_after = months_to_reach(remaining, base + extra)
            detail = f"You've spent {fmt_inr(cut['amount'])} more on {cut['category']} than usual this month."
            if n_before is not None and n_after is not None and n_before > n_after:
                detail += f" Putting that toward this goal each month could finish it {n_before - n_after} month(s) sooner."
            elif n_after is not None:
                detail += f" Putting that toward this goal each month could finish it in about {n_after} month(s)."
            suggestions.append({'type': 'reduce_category', 'kind': 'suggestion',
                                'title': f"Bring {cut['category']} back to your usual level",
                                'detail': detail, 'category': cut['category'],
                                'monthly_amount': money(extra)})
    return {'realistic': realistic, 'reasons': reasons, 'suggestions': suggestions,
            'sustainable_monthly': money(sustainable) if sustainable is not None else None}


def category_cuts(rows: List[Dict], excluded_ids: Set[str], today: date) -> List[Dict]:
    """
    Discretionary categories running above their usual same-day pace, largest
    gap first. One-off big purchases are left out: they are not a monthly habit
    that can be cut.
    """
    pace = category_pace(rows, excluded_ids, today, drop_one_offs=True)
    if pace['months_with_data'] < 2:
        return []
    out = []
    for c in DISCRETIONARY:
        p = pace['categories'].get(c)
        if not p or p['usual_same_day'] is None:
            continue
        gap = p['mtd'] - p['usual_same_day']
        if gap >= 500:
            out.append({'category': c, 'amount': round(gap, 2), 'mtd': p['mtd'],
                        'usual': p['usual_same_day']})
    return sorted(out, key=lambda x: -x['amount'])


# ------------------------------------------------------------
# I/O shell
# ------------------------------------------------------------

def _wrap(e: Exception):
    if is_schema_missing(e):
        raise SchemaMissing(MIGRATION_HINT) from e
    raise e


class GoalsPlanner:

    GOAL_FIELDS = ('name', 'icon', 'target_amount', 'target_date', 'initial_amount',
                   'linked_roundup_goal_id', 'priority', 'status')

    # ---- loading ---------------------------------------------------
    @staticmethod
    def _goals(user_id: str, include_archived: bool = False) -> List[Dict]:
        try:
            q = db().table('financial_goals').select('*').eq('user_id', user_id)
            rows = q.order('created_at').execute().data or []
        except Exception as e:
            _wrap(e)
        return [g for g in rows if include_archived or g.get('status') != 'archived']

    @staticmethod
    def _owned_goal(user_id: str, goal_id: str) -> Dict:
        try:
            rows = db().table('financial_goals').select('*').eq('id', goal_id).eq('user_id', user_id) \
                .execute().data or []
        except Exception as e:
            if is_schema_missing(e):
                raise SchemaMissing(MIGRATION_HINT) from e
            raise GoalNotFound(goal_id) from e  # e.g. malformed uuid
        if not rows:
            raise GoalNotFound(goal_id)
        return rows[0]

    @staticmethod
    def _contributions(user_id: str, goal_ids: List[str]) -> List[Dict]:
        if not goal_ids:
            return []
        try:
            return db().table('goal_contributions').select('*').eq('user_id', user_id) \
                .in_('goal_id', goal_ids).order('contributed_on').execute().data or []
        except Exception as e:
            _wrap(e)

    @staticmethod
    def _transfers(user_id: str, goals: List[Dict]) -> List[Dict]:
        if not any(g.get('linked_roundup_goal_id') for g in goals):
            return []
        try:
            return db().table('savings_transfers').select('goal_id, amount, status, confirmed_at, created_at') \
                .eq('user_id', user_id).eq('status', 'confirmed').execute().data or []
        except Exception:
            return []  # migration 002 not applied: no transfers to count

    @staticmethod
    def _with_progress(goals: List[Dict], contributions: List[Dict], transfers: List[Dict], today: date):
        for g in goals:
            g['progress'] = goal_progress(g, contributions, transfers, today)
        return goals

    # ---- reads -----------------------------------------------------
    @staticmethod
    def list_goals(user_id: str, include_archived: bool = False, today: Optional[date] = None) -> Dict:
        today = today or date.today()
        goals = GoalsPlanner._goals(user_id, include_archived)
        contributions = GoalsPlanner._contributions(user_id, [g['id'] for g in goals])
        GoalsPlanner._with_progress(goals, contributions, GoalsPlanner._transfers(user_id, goals), today)
        active = [g for g in goals if g.get('status') == 'active']
        return {
            'goals': goals,
            'summary': {
                'active_goals': len(active),
                'total_target': money(sum(dec(g['target_amount']) for g in active)),
                'total_saved': money(sum(dec(g['progress']['saved']) for g in active)),
                'total_required_monthly': money(sum(dec(g['progress']['required_monthly'] or 0) for g in active)),
            },
        }

    @staticmethod
    def context(user_id: str, today: Optional[date] = None, rows: Optional[List[Dict]] = None,
                excluded: Optional[Set[str]] = None) -> Dict:
        """Goals with progress + savings capacity + category cuts (shared with the agent)."""
        from backend.services.budget_coach import BudgetCoach
        today = today or date.today()
        goals = GoalsPlanner._goals(user_id)
        contributions = GoalsPlanner._contributions(user_id, [g['id'] for g in goals])
        GoalsPlanner._with_progress(goals, contributions, GoalsPlanner._transfers(user_id, goals), today)
        if rows is None:
            rows = load_transactions(user_id, today.replace(day=1) - relativedelta(months=CAPACITY_MONTHS))
        excluded = BudgetCoach.savings_transfer_ids(user_id) if excluded is None else excluded
        profile = load_profile(user_id)
        capacity = savings_capacity(rows, excluded, today, profile.get('monthly_income'))
        active = [g for g in goals if g.get('status') == 'active']
        alloc = allocate_capacity(active, capacity['monthly'] if capacity else None)
        return {'goals': goals, 'active': active, 'capacity': capacity, 'allocation': alloc,
                'category_cuts': category_cuts(rows, excluded, today)}

    @staticmethod
    def get_goal(user_id: str, goal_id: str, today: Optional[date] = None) -> Dict:
        today = today or date.today()
        goal = GoalsPlanner._owned_goal(user_id, goal_id)
        contributions = GoalsPlanner._contributions(user_id, [goal_id])
        goal['progress'] = goal_progress(goal, contributions, GoalsPlanner._transfers(user_id, [goal]), today)
        goal['contributions'] = sorted(contributions, key=lambda c: (str(c.get('contributed_on')),
                                                                     str(c.get('created_at') or '')), reverse=True)
        return goal

    @staticmethod
    def plan(user_id: str, goal_id: str, today: Optional[date] = None) -> Dict:
        today = today or date.today()
        GoalsPlanner._owned_goal(user_id, goal_id)  # 404 before any heavy work
        ctx = GoalsPlanner.context(user_id, today)
        goal = next((g for g in ctx['goals'] if g['id'] == goal_id), None)
        if goal is None:  # archived
            goal = GoalsPlanner.get_goal(user_id, goal_id, today)
        cap_for_goal = ctx['allocation'].get(goal_id)
        adj = suggest_adjustments(goal, goal['progress'], cap_for_goal,
                                  {'category_cuts': ctx['category_cuts']}, today) \
            if goal.get('status') in ACTIVE else {'realistic': True, 'reasons': [], 'suggestions': []}
        return {
            'goal': {k: goal.get(k) for k in ('id', 'name', 'icon', 'target_amount', 'target_date', 'status', 'priority')},
            'progress': goal['progress'],
            'capacity': ctx['capacity'],
            'capacity_for_goal': cap_for_goal,
            **adj,
            'disclaimer': 'Suggestions are estimates from your past income and spending, not guarantees. '
                          'Nothing changes until you apply one.',
        }

    # ---- writes ----------------------------------------------------
    @staticmethod
    def _validate_link(user_id: str, roundup_goal_id: Optional[str]):
        if not roundup_goal_id:
            return
        try:
            rows = db().table('savings_goals').select('id').eq('id', roundup_goal_id) \
                .eq('user_id', user_id).execute().data or []
        except Exception:
            rows = []
        if not rows:
            raise GoalError('That round-up goal was not found.')

    @staticmethod
    def create_goal(user_id: str, data: Dict, today: Optional[date] = None) -> Dict:
        today = today or date.today()
        GoalsPlanner._validate_link(user_id, data.get('linked_roundup_goal_id'))
        row = {k: data.get(k) for k in GoalsPlanner.GOAL_FIELDS if data.get(k) is not None}
        row.update(user_id=user_id, status='active', start_date=today.isoformat())
        if isinstance(row.get('target_date'), date):
            row['target_date'] = row['target_date'].isoformat()
        for k in ('target_amount', 'initial_amount'):
            if k in row:
                row[k] = money(row[k])
        if dec(row.get('initial_amount')) >= dec(row['target_amount']):
            row.update(status='achieved', achieved_at=now_iso())
        try:
            created = db().table('financial_goals').insert(row).execute().data[0]
        except Exception as e:
            _wrap(e)
        return GoalsPlanner.get_goal(user_id, created['id'], today)

    @staticmethod
    def update_goal(user_id: str, goal_id: str, changes: Dict, today: Optional[date] = None) -> Dict:
        today = today or date.today()
        goal = GoalsPlanner._owned_goal(user_id, goal_id)
        if 'linked_roundup_goal_id' in changes:
            GoalsPlanner._validate_link(user_id, changes['linked_roundup_goal_id'])
        update = {k: v for k, v in changes.items() if k in GoalsPlanner.GOAL_FIELDS}
        if isinstance(update.get('target_date'), date):
            update['target_date'] = update['target_date'].isoformat()
        for k in ('target_amount', 'initial_amount'):
            if update.get(k) is not None:
                update[k] = money(update[k])
        if not update:
            return GoalsPlanner.get_goal(user_id, goal_id, today)
        update['updated_at'] = now_iso()
        try:
            db().table('financial_goals').update(update).eq('id', goal_id).eq('user_id', user_id).execute()
        except Exception as e:
            _wrap(e)
        return GoalsPlanner._sync_achieved(user_id, goal_id, today) if goal.get('status') != 'archived' \
            else GoalsPlanner.get_goal(user_id, goal_id, today)

    @staticmethod
    def archive_goal(user_id: str, goal_id: str) -> None:
        GoalsPlanner._owned_goal(user_id, goal_id)
        db().table('financial_goals').update({'status': 'archived', 'updated_at': now_iso()}) \
            .eq('id', goal_id).eq('user_id', user_id).execute()

    @staticmethod
    def add_contribution(user_id: str, goal_id: str, amount: float, contributed_on: Optional[date] = None,
                         note: Optional[str] = None, client_request_id: Optional[str] = None,
                         today: Optional[date] = None) -> Dict:
        today = today or date.today()
        goal = GoalsPlanner._owned_goal(user_id, goal_id)
        if goal.get('status') == 'archived':
            raise GoalError('This goal is archived.')
        when = contributed_on or today
        if when > today:
            raise GoalError('A contribution cannot be dated in the future.')
        value = dec(amount)
        if value == 0:
            raise GoalError('Amount must not be zero.')

        if client_request_id:  # idempotent retry / double tap
            try:
                prior = db().table('goal_contributions').select('*').eq('user_id', user_id) \
                    .eq('client_request_id', client_request_id).execute().data or []
            except Exception as e:
                _wrap(e)
            if prior:
                if prior[0].get('goal_id') != goal_id:
                    raise GoalError('This request id was already used for another goal.')
                return {'contribution': prior[0], 'duplicate': True,
                        'goal': GoalsPlanner.get_goal(user_id, goal_id, today)}

        if value < 0:
            current = GoalsPlanner.get_goal(user_id, goal_id, today)['progress']
            if dec(current['saved']) + value < 0:
                raise GoalError(f"You can withdraw at most {fmt_inr(current['saved'])} from this goal.")

        row = {'goal_id': goal_id, 'user_id': user_id, 'amount': money(value),
               'contributed_on': when.isoformat(), 'note': (note or None),
               'client_request_id': client_request_id or str(uuid.uuid4())}
        try:
            saved = db().table('goal_contributions').insert(row).execute().data[0]
        except Exception as e:
            _wrap(e)
        return {'contribution': saved, 'duplicate': False,
                'goal': GoalsPlanner._sync_achieved(user_id, goal_id, today)}

    @staticmethod
    def delete_contribution(user_id: str, goal_id: str, contribution_id: str,
                            today: Optional[date] = None) -> Dict:
        today = today or date.today()
        GoalsPlanner._owned_goal(user_id, goal_id)
        try:
            rows = db().table('goal_contributions').select('id, amount').eq('id', contribution_id) \
                .eq('goal_id', goal_id).eq('user_id', user_id).execute().data or []
        except Exception as e:
            if is_schema_missing(e):
                raise SchemaMissing(MIGRATION_HINT) from e
            rows = []
        if not rows:
            raise GoalNotFound(contribution_id)
        if dec(rows[0]['amount']) > 0:
            current = GoalsPlanner.get_goal(user_id, goal_id, today)['progress']
            if dec(current['saved']) - dec(rows[0]['amount']) < 0:
                raise GoalError('Removing this would make the saved amount negative; remove the withdrawal first.')
        db().table('goal_contributions').delete().eq('id', contribution_id).eq('user_id', user_id).execute()
        return GoalsPlanner._sync_achieved(user_id, goal_id, today)

    @staticmethod
    def _sync_achieved(user_id: str, goal_id: str, today: date) -> Dict:
        """Mark achieved when saved reaches the target; back to active if it drops below."""
        goal = GoalsPlanner.get_goal(user_id, goal_id, today)
        reached = goal['progress']['status'] == 'achieved'
        new_status = None
        if reached and goal.get('status') in ACTIVE:
            new_status = {'status': 'achieved', 'achieved_at': now_iso()}
        elif not reached and goal.get('status') == 'achieved':
            new_status = {'status': 'active', 'achieved_at': None}
        if new_status:
            db().table('financial_goals').update({**new_status, 'updated_at': now_iso()}) \
                .eq('id', goal_id).eq('user_id', user_id).execute()
            goal.update(new_status)
        return goal
