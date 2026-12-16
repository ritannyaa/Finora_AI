import 'intelligence_json.dart';

/// A proactive insight. `textSource` tells whether the wording came from
/// the AI (checked against the computed facts) or from a template.
class AgentInsight {
  final String? id;
  final String type;
  final String kind; // insight | cash_flow
  final String severity;
  final String title;
  final String text;
  final String textSource; // ai | template
  final String label;
  final String status;
  final String? goalId;

  AgentInsight({
    this.id,
    required this.type,
    required this.kind,
    required this.severity,
    required this.title,
    required this.text,
    required this.textSource,
    required this.label,
    required this.status,
    this.goalId,
  });

  bool get isAiWorded => textSource == 'ai';

  factory AgentInsight.fromJson(Map<String, dynamic> j) => AgentInsight(
        id: jStr(j['id']),
        type: jStr(j['type']) ?? '',
        kind: jStr(j['kind']) ?? 'insight',
        severity: jStr(j['severity']) ?? 'low',
        title: jStr(j['title']) ?? '',
        text: jStr(j['text']) ?? '',
        textSource: jStr(j['text_source']) ?? 'template',
        label: jStr(j['label']) ?? 'Insight',
        status: jStr(j['status']) ?? 'new',
        goalId: jStr(j['goal_id']),
      );
}

class SimulationSeriesPoint {
  final DateTime date;
  final double baseline;
  final double simulated;

  SimulationSeriesPoint({required this.date, required this.baseline, required this.simulated});

  factory SimulationSeriesPoint.fromJson(Map<String, dynamic> j) => SimulationSeriesPoint(
        date: jDate(j['date']) ?? DateTime.now(),
        baseline: jDoubleOr(j['baseline']),
        simulated: jDoubleOr(j['simulated']),
      );
}

class SimulationGoalImpact {
  final String name;
  final double? monthlyBefore;
  final double? monthlyAfter;
  final DateTime? completionBefore;
  final DateTime? completionAfter;
  final int? monthsChange;
  final String? note;

  SimulationGoalImpact({
    required this.name,
    this.monthlyBefore,
    this.monthlyAfter,
    this.completionBefore,
    this.completionAfter,
    this.monthsChange,
    this.note,
  });

  factory SimulationGoalImpact.fromJson(Map<String, dynamic> j) => SimulationGoalImpact(
        name: jStr(j['name']) ?? 'Goal',
        monthlyBefore: jDouble(j['monthly_before']),
        monthlyAfter: jDouble(j['monthly_after']),
        completionBefore: jDate(j['completion_before']),
        completionAfter: jDate(j['completion_after']),
        monthsChange: jInt(j['months_change']),
        note: jStr(j['note']),
      );
}

class SimulationCashSummary {
  final String mode;
  final double? beforePayday;
  final double? lowestBalance;
  final DateTime? lowestDate;
  final DateTime? shortageDate;
  final double endBalance;

  SimulationCashSummary({
    required this.mode,
    this.beforePayday,
    this.lowestBalance,
    this.lowestDate,
    this.shortageDate,
    required this.endBalance,
  });

  factory SimulationCashSummary.fromJson(Map<String, dynamic> j) => SimulationCashSummary(
        mode: jStr(j['mode']) ?? 'net_change',
        beforePayday: jDouble(j['before_payday']),
        lowestBalance: jDouble(j['lowest_balance']),
        lowestDate: jDate(j['lowest_date']),
        shortageDate: jDate(j['shortage_date']),
        endBalance: jDoubleOr(j['end_balance']),
      );
}

/// The result of a what-if. Always hypothetical: nothing was saved.
class SimulationResult {
  final bool understood;
  final String? clarification;
  final String type;
  final double amount;
  final String verdict; // comfortable | tight | not_recommended | unknown
  final String headline;
  final List<String> reasons;
  final String confidence;
  final SimulationCashSummary? baseline;
  final SimulationCashSummary? simulated;
  final List<SimulationSeriesPoint> series;
  final List<Map<String, dynamic>> billsAtRisk;
  final List<SimulationGoalImpact> goalsImpact;
  final List<String> assumptions;
  final String disclaimer;
  final String understoodBy; // ai | rules

  SimulationResult({
    required this.understood,
    this.clarification,
    required this.type,
    required this.amount,
    required this.verdict,
    required this.headline,
    required this.reasons,
    required this.confidence,
    this.baseline,
    this.simulated,
    required this.series,
    required this.billsAtRisk,
    required this.goalsImpact,
    required this.assumptions,
    required this.disclaimer,
    required this.understoodBy,
  });

  factory SimulationResult.fromJson(Map<String, dynamic> j) {
    final cf = jMap(j['cash_flow']);
    final scenario = jMap(j['scenario']);
    return SimulationResult(
      understood: j['understood'] != false,
      clarification: jStr(j['clarification']),
      type: jStr(scenario['type'] ?? j['type']) ?? '',
      amount: jDoubleOr(scenario['amount']),
      verdict: jStr(j['verdict']) ?? 'unknown',
      headline: jStr(j['headline']) ?? '',
      reasons: jStrings(j['reasons']),
      confidence: jStr(j['confidence']) ?? 'low',
      baseline: cf['baseline'] is Map ? SimulationCashSummary.fromJson(jMap(cf['baseline'])) : null,
      simulated: cf['simulated'] is Map ? SimulationCashSummary.fromJson(jMap(cf['simulated'])) : null,
      series: jList(cf['series'], SimulationSeriesPoint.fromJson),
      billsAtRisk: jList(j['bills_at_risk'], (m) => m),
      goalsImpact: jList(j['goals_impact'], SimulationGoalImpact.fromJson),
      assumptions: jStrings(j['assumptions']),
      disclaimer: jStr(j['disclaimer']) ?? '',
      understoodBy: jStr(j['understood_by']) ?? 'rules',
    );
  }
}
