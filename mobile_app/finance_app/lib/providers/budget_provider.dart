import 'package:flutter/material.dart';
import '../models/budget_model.dart';
import '../services/budget_service.dart';

enum BudgetLoadState { initial, loading, loaded, error }

class BudgetProvider extends ChangeNotifier {
  BudgetStatus? _status;
  AIBudgetSuggestion? _aiSuggestion;
  BudgetLoadState _state = BudgetLoadState.initial;
  String? _errorMessage;
  bool _isGeneratingAI = false;
  bool _isSaving = false;

  BudgetStatus? get status => _status;
  AIBudgetSuggestion? get aiSuggestion => _aiSuggestion;
  BudgetLoadState get state => _state;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _state == BudgetLoadState.loading;
  bool get isGeneratingAI => _isGeneratingAI;
  bool get isSaving => _isSaving;
  bool get hasBudget => _status?.hasBudget == true;

  /// `silent` updates the numbers in place (no loading skeleton) — used
  /// when another screen's action changes the budget, e.g. confirming a
  /// subscription that now counts as a fixed cost.
  Future<void> fetchStatus({bool silent = false}) async {
    if (silent && _status != null) {
      try {
        _status = await BudgetService.getStatus();
        notifyListeners();
      } catch (_) {}
      return;
    }
    _state = BudgetLoadState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      _status = await BudgetService.getStatus();
      _state = BudgetLoadState.loaded;
    } catch (e) {
      _errorMessage = e.toString();
      _state = BudgetLoadState.error;
    }
    notifyListeners();
  }

  Future<void> generateAIBudget() async {
    _isGeneratingAI = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _aiSuggestion = await BudgetService.getAISuggestion();
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isGeneratingAI = false;
      notifyListeners();
    }
  }

  Future<bool> saveBudget(Map<String, double> budgets, {bool isAi = false}) async {
    _isSaving = true;
    notifyListeners();

    try {
      final success = await BudgetService.save(
        budgets: budgets,
        isAiSuggested: isAi,
      );
      if (success) {
        await fetchStatus();
      }
      return success;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception: ', '');
      return false;
    } finally {
      _isSaving = false;
      notifyListeners();
    }
  }

  /// Saves pay day / emergency buffer / current balance, then reloads so the
  /// cash-flow card reflects them. Returns false and sets [errorMessage] on failure.
  Future<bool> saveCashFlowSettings(Map<String, dynamic> fields) async {
    if (fields.isEmpty) return true;
    _isSaving = true;
    notifyListeners();
    try {
      await BudgetService.updateSettings(fields);
      await fetchStatus();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception: ', '');
      return false;
    } finally {
      _isSaving = false;
      notifyListeners();
    }
  }

  void clearAISuggestion() {
    _aiSuggestion = null;
    notifyListeners();
  }
}
