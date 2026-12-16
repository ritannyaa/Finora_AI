"""
Finora AI Financial Agent.

A. Proactive insights — watches the numbers the other engines produce
   (spending pace, upcoming payments, goals, unusual transactions) and
   turns important changes into short, personal insights.
B. What-if simulator — "Can I afford a ₹50,000 phone?", "What if I spend
   ₹5,000 more every month?", "What if I save ₹2,000 more?".

Division of labour (accuracy first):
  * every figure is computed by deterministic code from the user's data;
  * the LLM only (a) rewrites an insight's verified facts in friendlier
    words and (b) classifies a free-text question into a scenario type;
  * LLM wording is rejected if it contains any number that is not in the
    verified facts, and template text is used instead — also whenever
    Groq is unavailable or the daily AI quota is used up;
  * amounts in a question are read by a deterministic parser, never by
    the LLM.

Simulations work on in-memory copies and never write anything: no
transactions, balances, budgets, goals or savings records are touched.
"""

import re
from copy import deepcopy
from datetime import date, timedelta
from decimal import Decimal
from typing import Dict, List, Optional, Tuple

from backend.services.cash_flow_forecast import CashFlowForecaster, shortage_alert
from backend.services.goals_planner import GoalsPlanner, months_to_reach
from backend.services.intelligence_common import (
    AlertStore, SchemaMissing, add_months, category_pace, dec, fmt_inr, money, month_key, to_date,
)

SCENARIOS = ('one_time_purchase', 'recurring_spend', 'increase_savings')
MAX_AMOUNT = Decimal('100000000')  # ₹10 crore, same ceiling as budgets
NARRATE_LIMIT = 3
UPCOMING_WINDOW_DAYS = 7
SEVERITY_ORDER = {'high': 0, 'medium': 1, 'low': 2}


def _ai():
    """The shared Groq assistant, or None if it cannot be created (no key, import error)."""
    try:
        from backend.services.ai_service import ai_assistant
        return ai_assistant
    except Exception as e:
        print(f"AI assistant unavailable: {e}")
        return None


# ============================================================
# Free-text understanding (deterministic)
# ============================================================

_AMOUNT_RE = re.compile(
    r'(?P<cur>₹|\brs\.?|\binr)?\s*(?P<num>\d+(?:,\d+)*(?:\.\d+)?)\s*'
    r'(?P<unit>k\b|thousand\b|lakhs?\b|lacs?\b|l\b|crores?\b|cr\b)?'
    r'(?P<after>\s*(?:months?|mo\b|days?|years?|yrs?|weeks?|%|percent))?',
    re.IGNORECASE)
_UNITS = {'k': 1_000, 'thousand': 1_000, 'lakh': 100_000, 'lakhs': 100_000, 'lac': 100_000,
          'lacs': 100_000, 'l': 100_000, 'crore': 10_000_000, 'crores': 10_000_000, 'cr': 10_000_000}


def parse_amount(text: str) -> Optional[Decimal]:
    """
    The rupee amount in a question: '₹50,000', 'Rs 5000', '50k', '1.5 lakh',
    '2 crore'. Numbers that are durations or percentages ('10 months',
    '20%') are ignored. An amount with ₹/Rs or a unit wins over a bare number.
    """
    best: Optional[Tuple[int, Decimal]] = None
    for m in _AMOUNT_RE.finditer(text or ''):
        if m.group('after') and not m.group('unit'):
            continue
        try:
            value = Decimal(m.group('num').replace(',', ''))
        except Exception:
            continue
        unit = (m.group('unit') or '').lower()
        value *= _UNITS.get(unit, 1)
        strength = 2 if m.group('cur') else 1 if unit else 0
        if value <= 0:
            continue
        if best is None or strength > best[0]:
            best = (strength, value)
    return best[1].quantize(Decimal('0.01')) if best else None


_RECURRING_RE = re.compile(r'every\s+month|each\s+month|per\s+month|a\s+month|monthly|/\s*month|/mo\b|'
                           r'every\s+week|each\s+week|per\s+week|weekly', re.IGNORECASE)
_WEEKLY_RE = re.compile(r'every\s+week|each\s+week|per\s+week|weekly', re.IGNORECASE)
_SAVE_RE = re.compile(r'\bsav(e|es|ing|ings)\b|\binvest|put\s+aside|set\s+aside|\bsip\b', re.IGNORECASE)
_PURCHASE_RE = re.compile(r'afford|\bbuy|purchas|\bspend|\bget\s+(a|an|the)\b|\bpay\s+for|laptop|phone|'
                          r'trip|vacation|holiday|bike|car\b|tv\b|gift', re.IGNORECASE)


def classify_keywords(text: str) -> Optional[str]:
    if not text:
        return None
    recurring = bool(_RECURRING_RE.search(text))
    if recurring and _SAVE_RE.search(text):
        return 'increase_savings'
    if recurring:
        return 'recurring_spend'
    if _PURCHASE_RE.search(text):
        return 'one_time_purchase'
    return None


def parse_question(question: str, llm_type: Optional[str] = None) -> Dict:
    """Scenario from a question. The amount always comes from parse_amount."""
    amount = parse_amount(question)
    stype = llm_type if llm_type in SCENARIOS else classify_keywords(question)
    weekly = bool(_WEEKLY_RE.search(question or ''))
    if stype in ('recurring_spend', 'increase_savings') and weekly and amount is not None:
        amount = (amount * Decimal(52) / Decimal(12)).quantize(Decimal('0.01'))
    if stype is None:
        return {'ok': False, 'clarify': "I can simulate a one-time purchase, extra monthly spending, or "
                                        "extra monthly savings. Try: 'Can I afford a ₹50,000 phone?'"}
    if amount is None:
        return {'ok': False, 'type': stype,
                'clarify': {'one_time_purchase': "How much would it cost? e.g. 'Can I afford a ₹60,000 laptop?'",
                            'recurring_spend': "How much extra each month? e.g. '₹5,000 more every month'",
                            'increase_savings': "How much more each month? e.g. 'save ₹2,000 more every month'",
                            }[stype]}
    if amount > MAX_AMOUNT:
        return {'ok': False, 'type': stype, 'clarify': 'That amount is larger than Finora can simulate (₹10 crore).'}
    return {'ok': True, 'type': stype, 'amount': amount, 'weekly_converted': weekly and stype != 'one_time_purchase'}


# ============================================================
# Narration guard
# ============================================================

_NUM_RE = re.compile(r'\d[\d,]*(?:\.\d+)?')


def _numbers(text: str) -> List[Decimal]:
    out = []
    for m in _NUM_RE.finditer(text or ''):
        try:
            out.append(Decimal(m.group().replace(',', '').rstrip('.')))
        except Exception:
            pass
    return out


def _fact_numbers(facts) -> List[Decimal]:
    vals = []
    if isinstance(facts, dict):
        for v in facts.values():
            vals.extend(_fact_numbers(v))
    elif isinstance(facts, (list, tuple)):
        for v in facts:
            vals.extend(_fact_numbers(v))
    elif isinstance(facts, (int, float, Decimal)) and not isinstance(facts, bool):
        vals.append(dec(facts))
    elif isinstance(facts, str):
        vals.extend(_numbers(facts))
    return vals


def narration_is_faithful(text: str, template: str, facts: Dict) -> bool:
    """True only if every number in `text` appears in the template or the facts (rounding tolerated)."""
    if not text or len(text) > 400:
        return False
    allowed = _numbers(template) + _fact_numbers(facts)
    for n in _numbers(text):
        if not any(abs(n - a) < Decimal('0.01') or n == a.quantize(Decimal('1')) for a in allowed):
            return False
    return True


def narrate(user_id: str, template: str, facts: Dict) -> Dict:
    """LLM wording if it is faithful to the facts, else the template. Never raises."""
    ai = _ai()
    if ai is None:
        return {'text': template, 'source': 'template'}
    try:
        res = ai.narrate_insight(user_id, template, facts)
    except Exception as e:
        print(f"Narration failed: {e}")
        return {'text': template, 'source': 'template'}
    text = (res or {}).get('text')
    if res and res.get('success') and narration_is_faithful(text, template, facts):
        return {'text': text.strip(), 'source': 'ai'}
    return {'text': template, 'source': 'template'}


# ============================================================
# Proactive insights (pure)
# ============================================================

def build_insights(today: date, forecast: Dict, pace: Dict, goals_ctx: Optional[Dict],
                   new_anomalies: int) -> List[Dict]:
    out: List[Dict] = []
    mk = month_key(today)

    # 1. Spending trend vs the same point in previous months
    total = pace.get('total') or {}
    if pace.get('months_with_data', 0) >= 2 and today.day >= 5 and total.get('usual_same_day'):
        mtd, usual = total['mtd'], total['usual_same_day']
        diff = mtd - usual
        if usual > 0 and mtd / usual >= 1.2 and diff >= 1000:
            top = max(((c, p['mtd'] - (p['usual_same_day'] or 0)) for c, p in pace['categories'].items()
                       if c not in ('income', 'transfers')), key=lambda x: x[1], default=(None, 0))
            pct = round((mtd / usual - 1) * 100)
            text = (f"Your spending is up {pct}% compared with your usual pattern: {fmt_inr(mtd)} so far this month "
                    f"vs about {fmt_inr(usual)} by this point usually.")
            if top[0] and top[1] > 0:
                text += f" {top[0].title()} is the biggest increase ({fmt_inr(top[1])} more)."
            out.append({'type': 'spending_up', 'severity': 'medium' if pct >= 40 else 'low',
                        'title': 'Spending is higher than usual', 'text': text,
                        'facts': {'month_to_date': mtd, 'usual_same_day': usual, 'percent_increase': pct,
                                  'top_category': top[0], 'top_category_increase': round(top[1], 2)},
                        'dedupe_key': f"insight:spending_up:{mk}", 'period_key': mk})
        elif usual > 0 and mtd / usual <= 0.8 and -diff >= 1000:
            pct = round((1 - mtd / usual) * 100)
            out.append({'type': 'spending_down', 'severity': 'low', 'title': 'Spending is lower than usual',
                        'text': (f"Nice — you've spent {pct}% less than usual so far this month "
                                 f"({fmt_inr(mtd)} vs about {fmt_inr(usual)})."),
                        'facts': {'month_to_date': mtd, 'usual_same_day': usual, 'percent_decrease': pct},
                        'dedupe_key': f"insight:spending_down:{mk}", 'period_key': mk})

    # 2. Several payments due soon
    soon = [b for b in forecast.get('upcoming_bills') or []
            if to_date(b['due_date']) and to_date(b['due_date']) <= today + timedelta(days=UPCOMING_WINDOW_DAYS)]
    if len(soon) >= 2:
        total_due = round(sum(b['amount'] for b in soon), 2)
        names = ', '.join(b['name'] for b in soon[:3]) + (' and more' if len(soon) > 3 else '')
        text = (f"You have {len(soon)} payments due in the next {UPCOMING_WINDOW_DAYS} days totalling "
                f"{fmt_inr(total_due)} ({names}).")
        severity = 'low'
        facts = {'count': len(soon), 'total': total_due, 'window_days': UPCOMING_WINDOW_DAYS,
                 'bills': [{'name': b['name'], 'amount': b['amount'], 'due_date': b['due_date']} for b in soon]}
        bal = (forecast.get('starting_balance') or {}).get('amount')
        if bal and bal > 0:
            share = round(total_due / bal * 100)
            facts['share_of_balance'] = share
            text += f" That's {share}% of your current balance."
            if share >= 30 or forecast.get('status') in ('shortage', 'below_buffer'):
                severity = 'medium'
        out.append({'type': 'upcoming_payments', 'severity': severity, 'title': 'Upcoming payments',
                    'text': text, 'facts': facts, 'period_key': today.isoformat(),
                    'dedupe_key': f"insight:upcoming:{today.isocalendar()[0]}-W{today.isocalendar()[1]:02d}"})

    # 3. Goals: behind schedule, or could finish sooner by trimming a category
    if goals_ctx:
        cuts = goals_ctx.get('category_cuts') or []
        cut = cuts[0] if cuts else None
        for g in goals_ctx.get('active') or []:
            p = g['progress']
            if p['status'] == 'achieved' or p['remaining'] <= 0:
                continue
            cap = goals_ctx['allocation'].get(g['id'])
            behind = p['status'] in ('behind', 'overdue') or (
                cap is not None and p['required_monthly'] is not None and p['required_monthly'] > cap)
            facts = {'goal': g['name'], 'saved': p['saved'], 'target': p['target'],
                     'required_monthly': p['required_monthly'], 'target_date': g.get('target_date')}
            sooner = None
            if cut:
                base = dec(p['pace_monthly'] or p['required_monthly'] or 0)
                before = months_to_reach(dec(p['remaining']), base) if base > 0 else None
                after = months_to_reach(dec(p['remaining']), base + dec(cut['amount']))
                if before is not None and after is not None and before > after:
                    sooner = before - after
                    facts.update(cut_category=cut['category'], cut_amount=cut['amount'], months_sooner=sooner)
            if behind:
                if p['status'] == 'overdue':
                    text = (f"'{g['name']}' passed its deadline with {fmt_inr(p['remaining'])} still to go. "
                            "Set a new date to get a fresh monthly plan.")
                else:
                    text = (f"'{g['name']}' is falling behind: {fmt_inr(p['saved'])} of {fmt_inr(p['target'])} saved. "
                            f"It needs {fmt_inr(p['required_monthly'])}/month to finish by {g.get('target_date')}.")
                if sooner:
                    text += (f" Reducing {cut['category']} spending by {fmt_inr(cut['amount'])} a month could "
                             f"help you reach it {sooner} month(s) sooner.")
                out.append({'type': 'goal_behind', 'severity': 'medium', 'title': f"Goal needs attention",
                            'text': text, 'facts': facts, 'goal_id': g['id'], 'period_key': mk,
                            'dedupe_key': f"insight:goal_behind:{g['id']}:{mk}"})
            elif sooner:
                out.append({'type': 'goal_sooner', 'severity': 'low', 'title': 'Reach your goal sooner',
                            'text': (f"Reducing unnecessary {cut['category']} spending by {fmt_inr(cut['amount'])} "
                                     f"a month could help you reach '{g['name']}' about {sooner} month(s) sooner."),
                            'facts': facts, 'goal_id': g['id'], 'period_key': mk,
                            'dedupe_key': f"insight:goal_sooner:{g['id']}:{mk}"})

    # 4. Unusual transactions waiting for review
    if new_anomalies:
        iso = today.isocalendar()
        out.append({'type': 'anomalies_pending', 'severity': 'low', 'title': 'Unusual activity to review',
                    'text': (f"You have {new_anomalies} unusual transaction{'s' if new_anomalies != 1 else ''} "
                             "to review. They may be fine — a quick look confirms it."),
                    'facts': {'count': new_anomalies}, 'period_key': today.isoformat(),
                    'dedupe_key': f"insight:anomalies:{iso[0]}-W{iso[1]:02d}"})

    for i in out:
        i['kind'] = 'insight'
    return sorted(out, key=lambda i: SEVERITY_ORDER[i['severity']])


# ============================================================
# What-if simulator (pure)
# ============================================================

def _summary(f: Dict) -> Dict:
    sh = f.get('shortage') or {}
    return {
        'mode': f['mode'], 'status': f['status'], 'message': f['message'],
        'before_payday': (f.get('before_payday') or {}).get('expected'),
        'lowest_balance': (f.get('lowest_point') or {}).get('expected'),
        'lowest_date': (f.get('lowest_point') or {}).get('date'),
        'lowest_pessimistic': min((p['low'] for p in f['points']), default=None) if f['mode'] == 'balance' else None,
        'end_balance': f['end_balance']['expected'],
        'shortage_date': sh.get('date'),
        'horizon_end': f['horizon_end'],
    }


def _funding(goals: List[Dict], capacity: Optional[float]) -> Dict[str, Decimal]:
    """Monthly amount each goal gets when `capacity` is shared by priority (capped at what it needs)."""
    left = dec(max(0.0, capacity)) if capacity is not None else None
    out = {}
    for g in sorted(goals, key=lambda g: (g.get('priority') or 3, str(g.get('created_at') or ''))):
        need = dec(g['progress']['required_monthly'] or 0)
        if left is None:
            out[g['id']] = need
        else:
            out[g['id']] = min(need, left)
            left = max(Decimal('0'), left - need)
    return out


def _goal_rows(goals: List[Dict], before: Dict[str, Decimal], after: Dict[str, Decimal], today: date) -> List[Dict]:
    rows = []
    for g in goals:
        rem = dec(g['progress']['remaining'])
        if rem <= 0:
            continue
        b, a = before.get(g['id']), after.get(g['id'])
        nb = months_to_reach(rem, b) if b is not None else None
        na = months_to_reach(rem, a) if a is not None else None
        rows.append({
            'goal_id': g['id'], 'name': g['name'], 'target_date': g.get('target_date'),
            'monthly_before': money(b) if b is not None else None, 'monthly_after': money(a) if a is not None else None,
            'completion_before': add_months(today, nb).isoformat() if nb is not None else None,
            'completion_after': add_months(today, na).isoformat() if na is not None else None,
            'months_change': (na - nb) if (na is not None and nb is not None) else None,
            'unfunded_after': a is not None and a <= 0,
            'kind': 'hypothetical',
        })
    return rows


def simulate(inputs: Dict, goals_ctx: Optional[Dict], scenario: Dict) -> Dict:
    """
    Run one scenario against copies of the user's data. Pure: `inputs` and
    `goals_ctx` are deep-copied first and nothing is written anywhere.
    """
    inputs, goals_ctx = deepcopy(inputs), deepcopy(goals_ctx)
    stype = scenario['type']
    amount = dec(scenario['amount'])
    if stype not in SCENARIOS or amount <= 0 or amount > MAX_AMOUNT:
        raise ValueError('Invalid scenario')
    today = inputs['today']
    goals = (goals_ctx or {}).get('active') or []
    cap_info = (goals_ctx or {}).get('capacity')
    capacity = cap_info['monthly'] if cap_info else None
    required_total = sum((dec(g['progress']['required_monthly'] or 0) for g in goals), Decimal('0'))

    baseline = CashFlowForecaster.forecast_from_inputs(inputs)
    reasons: List[str] = []
    assumptions: List[str] = list(baseline['assumptions'])
    goals_impact: List[Dict] = []
    label = scenario.get('label')

    if stype == 'one_time_purchase':
        when = to_date(scenario.get('date')) or today + timedelta(days=1)
        if when < today:
            raise ValueError('A planned purchase cannot be in the past')
        adjustments = {'events': [{'date': when.isoformat(), 'amount': float(amount), 'direction': 'debit',
                                   'label': label or 'Planned purchase'}]}
        headline_what = f"spending {fmt_inr(amount)}{(' on ' + label) if label else ''}"
        assumptions.append(f"The purchase is paid in full on {max(when, today + timedelta(days=1)).isoformat()}.")
    else:
        per_day = float(amount) * 12 / 365
        adjustments = {'daily_spend_delta': per_day}
        headline_what = (f"spending {fmt_inr(amount)} more every month" if stype == 'recurring_spend'
                         else f"saving {fmt_inr(amount)} more every month")
        assumptions.append(f"{fmt_inr(amount)}/month is spread evenly (about {fmt_inr(per_day)}/day).")

    sim = CashFlowForecaster.forecast_from_inputs(inputs, adjustments=adjustments)
    b, s = _summary(baseline), _summary(sim)

    # ---- bills that become unaffordable only because of this scenario ----
    base_risk = {(x['name'], x['date']) for x in (baseline.get('shortage') or {}).get('bills_at_risk', [])}
    bills_at_risk = [x for x in (sim.get('shortage') or {}).get('bills_at_risk', [])
                     if (x['name'], x['date']) not in base_risk]

    # ---- verdict from cash flow (when the balance is known) ---------------
    buffer = float(inputs.get('emergency_buffer') or 0)
    cash_verdict = None
    if sim['mode'] == 'balance':
        if s['lowest_balance'] is not None and s['lowest_balance'] < 0:
            cash_verdict = 'not_recommended'
            reasons.append(f"Your balance is projected to go negative around {s['shortage_date']} "
                           f"(lowest about {fmt_inr(s['lowest_balance'])}).")
        elif (s['lowest_balance'] is not None and s['lowest_balance'] < buffer) or \
                (s['lowest_pessimistic'] is not None and s['lowest_pessimistic'] < 0):
            cash_verdict = 'tight'
            reasons.append(f"You'd stay positive, but your lowest projected balance is about "
                           f"{fmt_inr(s['lowest_balance'])}"
                           + (f", below your {fmt_inr(buffer)} buffer." if s['lowest_balance'] < buffer else
                              "; a heavier-spending stretch could take you below zero."))
        else:
            cash_verdict = 'comfortable'
            reasons.append(f"Your balance is projected to stay above {fmt_inr(s['lowest_balance'])} "
                           f"through {s['horizon_end']}.")
        if bills_at_risk:
            reasons.append('These upcoming bills may not be covered: ' +
                           ', '.join(f"{x['name']} ({fmt_inr(x['amount'])} on {x['date']})" for x in bills_at_risk) + '.')

    # ---- verdict from monthly surplus / goals -------------------------------
    plan_verdict = None
    if capacity is not None:
        cap = dec(capacity)
        if stype == 'one_time_purchase':
            months_of_surplus = (amount / cap).quantize(Decimal('0.1')) if cap > 0 else None
            left = cap - amount
            if months_of_surplus is not None:
                reasons.append(f"It equals about {months_of_surplus} month(s) of your typical surplus "
                               f"({fmt_inr(cap)}/month).")
            if goals and left < required_total:
                short = required_total - max(Decimal('0'), left)
                reasons.append(f"Your goal contributions this month could fall short by about {fmt_inr(short)}.")
            plan_verdict = ('comfortable' if left >= required_total else 'tight' if amount <= cap * 2
                            else 'not_recommended')
            before = _funding(goals, capacity)
            after_this_month = _funding(goals, float(max(Decimal('0'), left)))
            for row in _goal_rows(goals, before, after_this_month, today):
                row.pop('completion_after', None)
                row.pop('months_change', None)
                row['note'] = 'Funding this month only; later months are unaffected.'
                goals_impact.append(row)
            if cap > 0 and goals:
                delay = months_to_reach(amount, cap)
                reasons.append(f"If this money would otherwise go to your goals, they could be delayed by "
                               f"up to {delay} month(s).")
        elif stype == 'recurring_spend':
            after_cap = cap - amount
            plan_verdict = ('comfortable' if after_cap >= required_total else 'tight' if after_cap >= 0
                            else 'not_recommended')
            reasons.append(f"Your typical monthly surplus would drop from {fmt_inr(cap)} to {fmt_inr(after_cap)}; "
                           f"that's {fmt_inr(amount * 12)} a year.")
            goals_impact = _goal_rows(goals, _funding(goals, capacity), _funding(goals, float(after_cap)), today)
        else:  # increase_savings
            current = sum((dec(g['progress']['pace_monthly'] or 0) for g in goals), Decimal('0'))
            total = current + amount
            plan_verdict = ('comfortable' if total <= cap * Decimal('0.9') else 'tight' if total <= cap
                            else 'not_recommended')
            reasons.append(f"You'd set aside about {fmt_inr(total)}/month in total vs a typical surplus of "
                           f"{fmt_inr(cap)}/month — {fmt_inr(amount * 12)} more a year.")
    elif stype == 'recurring_spend':
        reasons.append(f"That adds up to {fmt_inr(amount * 12)} a year.")
    elif stype == 'increase_savings':
        reasons.append(f"That adds up to {fmt_inr(amount * 12)} a year.")

    if stype == 'increase_savings' and goals:
        target = next((g for g in goals if g['id'] == scenario.get('goal_id')), None) or \
            sorted(goals, key=lambda g: (g.get('priority') or 3, str(g.get('created_at') or '')))[0]
        base = dec(target['progress']['pace_monthly'] or 0)
        if base <= 0:
            base = dec(target['progress']['required_monthly'] or 0)
            assumptions.append(f"No recent contributions to '{target['name']}', so its planned "
                               f"{fmt_inr(base)}/month is used as the starting point.")
        goals_impact = _goal_rows([target], {target['id']: base}, {target['id']: base + amount}, today)
        if goals_impact and goals_impact[0]['months_change']:
            reasons.append(f"'{target['name']}' could be reached {-goals_impact[0]['months_change']} month(s) sooner "
                           f"(around {goals_impact[0]['completion_after']}).")

    # ---- overall verdict ----------------------------------------------------
    # A one-off purchase is judged on cash (can the balance carry it and the
    # bills?); its effect on goals is reported as a reason. A recurring change
    # must also be sustainable month after month, so the more cautious of the
    # cash and monthly-surplus views wins.
    rank = {'comfortable': 0, 'tight': 1, 'not_recommended': 2}
    if stype == 'one_time_purchase' and cash_verdict:
        verdict = cash_verdict
    else:
        known = [v for v in (cash_verdict, plan_verdict) if v]
        verdict = max(known, key=lambda v: rank[v]) if known else 'unknown'
    if verdict == 'unknown':
        reasons.append("Finora doesn't know your current balance or regular income, so it can't judge "
                       "affordability yet. Add them in Budget settings.")
    if stype == 'increase_savings':
        headline = {'comfortable': f"Saving {fmt_inr(amount)} more each month looks manageable.",
                    'tight': f"Saving {fmt_inr(amount)} more each month is possible but would be tight.",
                    'not_recommended': f"Saving {fmt_inr(amount)} more each month may be more than your budget allows.",
                    'unknown': f"Not enough data to judge saving {fmt_inr(amount)} more each month."}[verdict]
    else:
        headline = {'comfortable': f"Looks affordable: {headline_what} should leave you with a cushion.",
                    'tight': f"Possible but tight: {headline_what} leaves little room.",
                    'not_recommended': f"Not recommended right now: {headline_what} may leave you short.",
                    'unknown': f"Not enough data to judge {headline_what}."}[verdict]

    confidence = sim['confidence'] if sim['mode'] == 'balance' else ('low' if capacity is None else 'medium')
    return {
        'hypothetical': True,
        'scenario': {'type': stype, 'amount': money(amount), 'label': label,
                     'date': scenario.get('date').isoformat() if isinstance(scenario.get('date'), date)
                     else scenario.get('date')},
        'verdict': verdict,
        'headline': headline,
        'reasons': reasons,
        'confidence': confidence,
        'cash_flow': {'baseline': b, 'simulated': s,
                      'series': [{'date': p0['date'], 'baseline': p0['expected'], 'simulated': p1['expected']}
                                 for p0, p1 in zip(baseline['points'], sim['points'])]},
        'bills_at_risk': bills_at_risk,
        'goals_impact': goals_impact,
        'capacity': cap_info,
        'assumptions': assumptions,
        'disclaimer': 'This is a hypothetical estimate based on your past patterns. Nothing in your '
                      'accounts, budgets or goals was changed.',
    }


# ============================================================
# I/O shell
# ============================================================

class FinancialAgent:

    @staticmethod
    def _context(user_id: str, today: date) -> Tuple[Dict, Optional[Dict]]:
        inputs = CashFlowForecaster.load_inputs(user_id, today)
        try:
            goals_ctx = GoalsPlanner.context(user_id, today, rows=inputs['rows'], excluded=inputs['excluded_ids'])
        except SchemaMissing:
            goals_ctx = None
        return inputs, goals_ctx

    @staticmethod
    def simulate(user_id: str, scenario: Dict, today: Optional[date] = None) -> Dict:
        today = today or date.today()
        inputs, goals_ctx = FinancialAgent._context(user_id, today)
        result = simulate(inputs, goals_ctx, scenario)
        if goals_ctx is None:
            result['assumptions'].append('Goals are unavailable until migration 003 is applied.')
        return result

    @staticmethod
    def ask(user_id: str, question: str, today: Optional[date] = None, use_ai: bool = True) -> Dict:
        llm_type, understood_by = None, 'rules'
        if use_ai:
            ai = _ai()
            if ai is not None:
                try:
                    res = ai.classify_scenario(user_id, question)
                    if res.get('success') and res.get('type') in SCENARIOS:
                        llm_type, understood_by = res['type'], 'ai'
                except Exception as e:
                    print(f"Scenario classification failed: {e}")
        parsed = parse_question(question, llm_type)
        if not parsed['ok']:
            return {'understood': False, 'clarification': parsed['clarify'], 'type': parsed.get('type'),
                    'hypothetical': True}
        result = FinancialAgent.simulate(user_id, {'type': parsed['type'], 'amount': parsed['amount']}, today)
        if parsed.get('weekly_converted'):
            result['assumptions'].append('A weekly amount was converted to monthly (× 52 / 12).')
        return {'understood': True, 'understood_by': understood_by, 'question': question, **result}

    @staticmethod
    def insights(user_id: str, today: Optional[date] = None, narrate_with_ai: bool = True) -> Dict:
        from backend.services.financial_anomalies import FinancialAlerts
        today = today or date.today()
        inputs, goals_ctx = FinancialAgent._context(user_id, today)
        forecast = CashFlowForecaster.forecast_from_inputs(inputs)
        pace = category_pace(inputs['rows'], inputs['excluded_ids'], today)

        stored_ok = True
        try:
            new_anomalies = len(FinancialAlerts.list_alerts(user_id, status='new', kind='anomaly', limit=200))
        except SchemaMissing:
            new_anomalies, stored_ok = 0, False

        insights = build_insights(today, forecast, pace, goals_ctx, new_anomalies)
        shortage = shortage_alert(forecast)

        if not stored_ok:  # migration 003 missing: still useful, just not remembered
            return {'insights': [{**i, 'status': 'new', 'id': None} for i in insights],
                    'forecast_status': {'status': forecast['status'], 'message': forecast['message']},
                    'stored': False, 'generated_at': today.isoformat()}

        to_store = [{**i, 'confidence': None, 'message': i['text'], 'evidence': i['facts'],
                     'transaction_id': None} for i in insights]
        if shortage:
            to_store.append(shortage)
        AlertStore.upsert(user_id, to_store)

        keys = [i['dedupe_key'] for i in insights]
        stored = AlertStore.existing(user_id, keys)
        active_cash = [a for a in FinancialAlerts.list_alerts(user_id, status='active', kind='cash_flow', limit=5)]

        out, narrated = [], 0
        for i in insights:
            row = stored.get(i['dedupe_key'])
            if row and row.get('status') in ('dismissed', 'expected'):
                continue
            text, source = i['text'], 'template'
            if row and row.get('narrative'):
                text, source = row['narrative'], 'ai'
            elif row and narrate_with_ai and narrated < NARRATE_LIMIT:
                narrated += 1
                n = narrate(user_id, i['text'], i['facts'])
                text, source = n['text'], n['source']
                if source == 'ai':
                    try:
                        from backend.services.intelligence_common import db
                        db().table('financial_alerts').update({'narrative': text}) \
                            .eq('id', row['id']).eq('user_id', user_id).execute()
                    except Exception as e:
                        print(f"Narrative not cached: {e}")
            out.append({**i, 'id': row.get('id') if row else None, 'status': row.get('status') if row else 'new',
                        'text': text, 'text_source': source,
                        'label': 'AI-worded insight' if source == 'ai' else 'Insight'})
        cash = [{'id': a['id'], 'type': a['type'], 'kind': 'cash_flow', 'severity': a['severity'],
                 'title': a['title'], 'text': a['message'], 'status': a['status'], 'text_source': 'template',
                 'label': 'Forecast', 'facts': a.get('evidence') or {}} for a in active_cash]
        merged = sorted(cash + out, key=lambda x: SEVERITY_ORDER.get(x['severity'], 3))
        return {'insights': merged,
                'forecast_status': {'status': forecast['status'], 'message': forecast['message'],
                                    'confidence': forecast['confidence']},
                'stored': True, 'generated_at': today.isoformat()}
