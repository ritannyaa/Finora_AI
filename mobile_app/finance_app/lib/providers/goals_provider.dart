import 'package:flutter/material.dart';

import '../models/financial_goal_model.dart';
import '../services/api_service.dart';
import '../services/intelligence_service.dart';

class GoalsProvider extends ChangeNotifier {
  List<FinancialGoal> _goals = [];
  GoalsSummary? _summary;
  bool _loading = false;
  String? _error;

  List<FinancialGoal> get goals => _goals;
  List<FinancialGoal> get activeGoals =>
      _goals.where((g) => g.status == 'active' || g.status == 'paused').toList();
  List<FinancialGoal> get achievedGoals => _goals.where((g) => g.status == 'achieved').toList();
  GoalsSummary? get summary => _summary;
  bool get isLoading => _loading;
  String? get error => _error;

  Future<void> fetchGoals() async {
    _loading = true;
    notifyListeners();
    try {
      final r = await IntelligenceService.getGoals();
      _goals = r.goals;
      _summary = r.summary;
      _error = null;
    } on ApiException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Could not load goals.';
    }
    _loading = false;
    notifyListeners();
  }

  void _replace(FinancialGoal g) {
    final i = _goals.indexWhere((x) => x.id == g.id);
    if (i >= 0) {
      _goals[i] = g;
    } else {
      _goals = [..._goals, g];
    }
    notifyListeners();
  }

  Future<FinancialGoal> createGoal({
    required String name,
    required double targetAmount,
    required DateTime targetDate,
    String icon = '🎯',
    double initialAmount = 0,
    int priority = 3,
  }) async {
    final g = await IntelligenceService.createGoal(
      name: name,
      targetAmount: targetAmount,
      targetDate: targetDate,
      icon: icon,
      initialAmount: initialAmount,
      priority: priority,
    );
    _replace(g);
    await fetchGoals(); // refresh totals
    return g;
  }

  Future<FinancialGoal> updateGoal(String id, Map<String, dynamic> changes) async {
    final g = await IntelligenceService.updateGoal(id, changes);
    _replace(g);
    return g;
  }

  Future<FinancialGoal> addContribution(String goalId, double amount,
      {String? note, String? requestId}) async {
    final g = await IntelligenceService.addContribution(goalId, amount, note: note, requestId: requestId);
    _replace(g);
    return g;
  }

  Future<void> archiveGoal(String id) async {
    await IntelligenceService.archiveGoal(id);
    _goals = _goals.where((g) => g.id != id).toList();
    notifyListeners();
  }

  void clear() {
    _goals = [];
    _summary = null;
    _error = null;
    notifyListeners();
  }
}
