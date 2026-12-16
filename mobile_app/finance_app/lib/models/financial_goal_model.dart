import 'intelligence_json.dart';

class GoalProgress {
  final double saved;
  final double target;
  final double remaining;
  final double percent;
  final int monthsLeft;
  final int daysLeft;
  final double? requiredMonthly; // null once the deadline has passed
  final double expectedByNow;
  final double? paceMonthly;
  final DateTime? projectedCompletion; // a prediction
  final String status; // on_track | ahead | behind | overdue | achieved
  final double fromContributions;
  final double fromRoundups;
  final double initial;

  GoalProgress({
    required this.saved,
    required this.target,
    required this.remaining,
    required this.percent,
    required this.monthsLeft,
    required this.daysLeft,
    this.requiredMonthly,
    required this.expectedByNow,
    this.paceMonthly,
    this.projectedCompletion,
    required this.status,
    required this.fromContributions,
    required this.fromRoundups,
    required this.initial,
  });

  factory GoalProgress.fromJson(Map<String, dynamic> j) {
    final b = jMap(j['saved_breakdown']);
    return GoalProgress(
      saved: jDoubleOr(j['saved']),
      target: jDoubleOr(j['target']),
      remaining: jDoubleOr(j['remaining']),
      percent: jDoubleOr(j['percent']),
      monthsLeft: jInt(j['months_left']) ?? 0,
      daysLeft: jInt(j['days_left']) ?? 0,
      requiredMonthly: jDouble(j['required_monthly']),
      expectedByNow: jDoubleOr(j['expected_by_now']),
      paceMonthly: jDouble(j['pace_monthly']),
      projectedCompletion: jDate(j['projected_completion']),
      status: jStr(j['status']) ?? 'on_track',
      fromContributions: jDoubleOr(b['contributions']),
      fromRoundups: jDoubleOr(b['linked_roundups']),
      initial: jDoubleOr(b['initial']),
    );
  }
}

class GoalContribution {
  final String id;
  final double amount;
  final DateTime? date;
  final String? note;

  GoalContribution({required this.id, required this.amount, this.date, this.note});

  bool get isWithdrawal => amount < 0;

  factory GoalContribution.fromJson(Map<String, dynamic> j) => GoalContribution(
        id: jStr(j['id']) ?? '',
        amount: jDoubleOr(j['amount']),
        date: jDate(j['contributed_on']),
        note: jStr(j['note']),
      );
}

class FinancialGoal {
  final String id;
  final String name;
  final String icon;
  final double targetAmount;
  final DateTime targetDate;
  final double initialAmount;
  final int priority;
  final String status; // active | paused | achieved | archived
  final String? linkedRoundupGoalId;
  final GoalProgress progress;
  final List<GoalContribution> contributions;

  FinancialGoal({
    required this.id,
    required this.name,
    required this.icon,
    required this.targetAmount,
    required this.targetDate,
    required this.initialAmount,
    required this.priority,
    required this.status,
    this.linkedRoundupGoalId,
    required this.progress,
    required this.contributions,
  });

  factory FinancialGoal.fromJson(Map<String, dynamic> j) => FinancialGoal(
        id: jStr(j['id']) ?? '',
        name: jStr(j['name']) ?? 'Goal',
        icon: jStr(j['icon']) ?? '🎯',
        targetAmount: jDoubleOr(j['target_amount']),
        targetDate: jDate(j['target_date']) ?? DateTime.now(),
        initialAmount: jDoubleOr(j['initial_amount']),
        priority: jInt(j['priority']) ?? 3,
        status: jStr(j['status']) ?? 'active',
        linkedRoundupGoalId: jStr(j['linked_roundup_goal_id']),
        progress: GoalProgress.fromJson(jMap(j['progress'])),
        contributions: jList(j['contributions'], GoalContribution.fromJson),
      );
}

class GoalSuggestion {
  final String type; // extend_deadline | increase_monthly | reduce_target | reduce_category
  final String title;
  final String detail;
  final Map<String, dynamic> apply; // PATCH payload; empty = advice only
  final bool feasible;

  GoalSuggestion({
    required this.type,
    required this.title,
    required this.detail,
    required this.apply,
    required this.feasible,
  });

  bool get canApply => apply.isNotEmpty;

  factory GoalSuggestion.fromJson(Map<String, dynamic> j) => GoalSuggestion(
        type: jStr(j['type']) ?? '',
        title: jStr(j['title']) ?? '',
        detail: jStr(j['detail']) ?? '',
        apply: jMap(j['apply']),
        feasible: j['feasible'] != false,
      );
}

class GoalPlan {
  final bool realistic;
  final List<String> reasons;
  final List<GoalSuggestion> suggestions;
  final double? capacityMonthly;
  final double? capacityForGoal;
  final double? sustainableMonthly;
  final String disclaimer;

  GoalPlan({
    required this.realistic,
    required this.reasons,
    required this.suggestions,
    this.capacityMonthly,
    this.capacityForGoal,
    this.sustainableMonthly,
    required this.disclaimer,
  });

  factory GoalPlan.fromJson(Map<String, dynamic> j) => GoalPlan(
        realistic: j['realistic'] != false,
        reasons: jStrings(j['reasons']),
        suggestions: jList(j['suggestions'], GoalSuggestion.fromJson),
        capacityMonthly: jDouble(jMap(j['capacity'])['monthly']),
        capacityForGoal: jDouble(j['capacity_for_goal']),
        sustainableMonthly: jDouble(j['sustainable_monthly']),
        disclaimer: jStr(j['disclaimer']) ?? '',
      );
}

class GoalsSummary {
  final int activeGoals;
  final double totalTarget;
  final double totalSaved;
  final double totalRequiredMonthly;

  GoalsSummary({
    required this.activeGoals,
    required this.totalTarget,
    required this.totalSaved,
    required this.totalRequiredMonthly,
  });

  factory GoalsSummary.fromJson(Map<String, dynamic> j) => GoalsSummary(
        activeGoals: jInt(j['active_goals']) ?? 0,
        totalTarget: jDoubleOr(j['total_target']),
        totalSaved: jDoubleOr(j['total_saved']),
        totalRequiredMonthly: jDoubleOr(j['total_required_monthly']),
      );
}
