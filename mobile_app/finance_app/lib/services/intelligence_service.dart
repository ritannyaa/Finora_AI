import 'dart:math';

import '../models/agent_models.dart';
import '../models/cash_flow_forecast_model.dart';
import '../models/financial_alert_model.dart';
import '../models/financial_goal_model.dart';
import 'api_service.dart';

/// Typed client for the intelligence features: cash-flow forecast, goals
/// planner, financial alerts and the AI agent (insights + what-if).
class IntelligenceService {
  IntelligenceService._();

  // ---------------- Cash flow ----------------
  static Future<CashFlowForecast> getForecast({int? horizonDays}) async {
    final q = horizonDays != null ? '?horizon_days=$horizonDays' : '';
    return CashFlowForecast.fromJson(await ApiService.getJson('/forecast/cash-flow$q'));
  }

  // ---------------- Goals ----------------
  static Future<({List<FinancialGoal> goals, GoalsSummary summary})> getGoals(
      {bool includeArchived = false}) async {
    final data = await ApiService.getJson('/goals/?include_archived=$includeArchived');
    final goals = (data['goals'] as List? ?? [])
        .whereType<Map>()
        .map((g) => FinancialGoal.fromJson(Map<String, dynamic>.from(g)))
        .toList();
    return (goals: goals, summary: GoalsSummary.fromJson(Map<String, dynamic>.from(data['summary'] ?? {})));
  }

  static Future<FinancialGoal> getGoal(String id) async =>
      FinancialGoal.fromJson(await ApiService.getJson('/goals/$id'));

  static Future<GoalPlan> getPlan(String id) async =>
      GoalPlan.fromJson(await ApiService.getJson('/goals/$id/plan'));

  static Future<FinancialGoal> createGoal({
    required String name,
    required double targetAmount,
    required DateTime targetDate,
    String icon = '🎯',
    double initialAmount = 0,
    int priority = 3,
    String? linkedRoundupGoalId,
  }) async {
    final data = await ApiService.postJson('/goals/', {
      'name': name,
      'icon': icon,
      'target_amount': targetAmount,
      'target_date': _iso(targetDate),
      'initial_amount': initialAmount,
      'priority': priority,
      if (linkedRoundupGoalId != null) 'linked_roundup_goal_id': linkedRoundupGoalId,
    });
    return FinancialGoal.fromJson(data);
  }

  static Future<FinancialGoal> updateGoal(String id, Map<String, dynamic> changes) async {
    final body = Map<String, dynamic>.from(changes);
    if (body['target_date'] is DateTime) body['target_date'] = _iso(body['target_date']);
    return FinancialGoal.fromJson(await ApiService.patchJson('/goals/$id', body));
  }

  static Future<void> archiveGoal(String id) async => ApiService.deleteJson('/goals/$id');

  /// [requestId] makes retries/double taps safe: the server records it once.
  static Future<FinancialGoal> addContribution(String goalId, double amount,
      {String? note, DateTime? date, String? requestId}) async {
    final data = await ApiService.postJson('/goals/$goalId/contributions', {
      'amount': amount,
      if (note != null && note.isNotEmpty) 'note': note,
      if (date != null) 'contributed_on': _iso(date),
      'client_request_id': requestId ?? newRequestId(),
    });
    return FinancialGoal.fromJson(Map<String, dynamic>.from(data['goal'] ?? {}));
  }

  static Future<FinancialGoal> deleteContribution(String goalId, String contributionId) async =>
      FinancialGoal.fromJson(await ApiService.deleteJson('/goals/$goalId/contributions/$contributionId'));

  // ---------------- Alerts ----------------
  static Future<List<FinancialAlert>> getAlerts({String status = 'active', String? kind}) async {
    final q = 'status=$status${kind != null ? '&kind=$kind' : ''}';
    final data = await ApiService.getJson('/alerts/?$q');
    return (data['alerts'] as List? ?? [])
        .whereType<Map>()
        .map((a) => FinancialAlert.fromJson(Map<String, dynamic>.from(a)))
        .toList();
  }

  static Future<int> unreadCount() async =>
      ((await ApiService.getJson('/alerts/unread-count'))['unread'] as num?)?.toInt() ?? 0;

  static Future<Map<String, dynamic>> scan() => ApiService.postJson('/alerts/scan');
  static Future<void> markAllSeen() => ApiService.postJson('/alerts/seen');
  static Future<void> setAlertStatus(String id, String action) =>
      ApiService.postJson('/alerts/$id/$action'); // seen | dismiss | expected

  static Future<AlertPreferences> getPreferences() async =>
      AlertPreferences.fromJson(await ApiService.getJson('/alerts/preferences'));

  static Future<AlertPreferences> updatePreferences(Map<String, dynamic> changes) async =>
      AlertPreferences.fromJson(await ApiService.putJson('/alerts/preferences', changes));

  // ---------------- Agent ----------------
  static Future<({List<AgentInsight> insights, String? forecastMessage, String? forecastStatus})>
      getInsights({bool narrate = true}) async {
    final data = await ApiService.getJson('/agent/insights?narrate=$narrate');
    final fs = Map<String, dynamic>.from(data['forecast_status'] ?? {});
    return (
      insights: (data['insights'] as List? ?? [])
          .whereType<Map>()
          .map((i) => AgentInsight.fromJson(Map<String, dynamic>.from(i)))
          .toList(),
      forecastMessage: fs['message']?.toString(),
      forecastStatus: fs['status']?.toString(),
    );
  }

  static Future<SimulationResult> simulate({
    required String type,
    required double amount,
    DateTime? date,
    String? label,
    String? goalId,
  }) async {
    final data = await ApiService.postJson('/agent/simulate', {
      'type': type,
      'amount': amount,
      if (date != null) 'date': _iso(date),
      if (label != null && label.isNotEmpty) 'label': label,
      if (goalId != null) 'goal_id': goalId,
    });
    return SimulationResult.fromJson(data);
  }

  static Future<SimulationResult> ask(String question) async =>
      SimulationResult.fromJson(await ApiService.postJson('/agent/ask', {'question': question}));

  // ---------------- helpers ----------------
  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String newRequestId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
  }
}
