import 'dart:async';

import 'package:flutter/material.dart';
import '../models/savings_model.dart';
import '../services/savings_service.dart';
import '../services/notification_service.dart';

class SavingsProvider extends ChangeNotifier {
  SavingsSummary? _summary;
  List<RoundUp> _history = [];
  bool _isLoading = false;
  bool _isProcessing = false;
  String? _errorMessage;

  SavingsSummary? get summary => _summary;
  List<RoundUp> get history => _history;
  bool get isLoading => _isLoading;
  bool get isProcessing => _isProcessing;
  String? get errorMessage => _errorMessage;
  bool get hasGoal => _summary?.hasGoal == true;

  /// `silent` refreshes without the loading skeleton, so a screen that is
  /// mid-flow (a transfer dialog, a snackbar) keeps its widgets mounted.
  Future<void> fetchAll({bool silent = false}) async {
    if (!silent) _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final results = await Future.wait([
        SavingsService.getSummary(),
        SavingsService.getHistory(limit: 30),
      ]);
      _summary = results[0] as SavingsSummary;
      _history = results[1] as List<RoundUp>;

      final total = _summary?.allTime.totalSaved;
      if (total != null) {
        // Fire-and-forget — a milestone check should never block the UI
        // or surface as a savings-load error if notifications fail.
        unawaited(NotificationService.checkSavingsMilestone(total));
      }
      unawaited(_syncTransferReminder());
    } catch (e) {
      _errorMessage = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  /// Weekly transfer reminder: only while enabled, not paused, and there
  /// is something worth moving (at or above the minimum, or an open
  /// transfer to finish). Otherwise any scheduled reminder is removed.
  Future<void> _syncTransferReminder() async {
    try {
      final s = _summary;
      final settings = s?.settings;
      final goal = s?.goal;
      final due = s != null &&
          goal != null &&
          settings != null &&
          settings.reminderEnabled &&
          settings.reminderWeekday != null &&
          !settings.isPaused &&
          s.transferReady;
      if (due) {
        await NotificationService.scheduleSavingsTransferReminder(
          weekday: settings.reminderWeekday!,
          amount: s.openTransfer?.amount ?? s.unsentAmount,
          goalName: goal.name,
        );
      } else {
        await NotificationService.cancelSavingsTransferReminder();
      }
    } catch (e) {
      debugPrint('Savings reminder sync failed: $e');
    }
  }

  Future<bool> createGoal({
    required String goalName,
    required double goalAmount,
    required int roundupLevel,
    String icon = '🎯',
    String? savingsUpiId,
    String savingsUpiName = 'My Savings',
    Map<String, dynamic> settings = const {},
  }) async {
    _isProcessing = true;
    notifyListeners();

    try {
      final success = await SavingsService.createGoal(
        goalName: goalName,
        goalAmount: goalAmount,
        roundupLevel: roundupLevel,
        icon: icon,
        savingsUpiId: savingsUpiId,
        savingsUpiName: savingsUpiName,
        settings: settings,
      );
      if (success) {
        // Process all existing transactions immediately
        await SavingsService.processAllTransactions();
        await fetchAll();
      }
      return success;
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  /// Edits the active goal in place — progress and history are kept.
  Future<bool> updateGoal({
    String? goalName,
    double? goalAmount,
    int? roundupLevel,
    String? icon,
    String? savingsUpiId,
    String? savingsUpiName,
    Map<String, dynamic> settings = const {},
  }) async {
    _isProcessing = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final success = await SavingsService.updateGoal(
        goalName: goalName,
        goalAmount: goalAmount,
        roundupLevel: roundupLevel,
        icon: icon,
        savingsUpiId: savingsUpiId,
        savingsUpiName: savingsUpiName,
        settings: settings,
      );
      if (success) await fetchAll();
      return success;
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  /// Pause / resume round-ups. Returns an error message, or null.
  Future<String?> setPaused(bool paused) async {
    try {
      await SavingsService.setPaused(paused);
      await fetchAll(silent: true);
      return null;
    } catch (e) {
      return e.toString().replaceFirst('Exception: ', '');
    }
  }

  /// Reserve pending round-ups for a transfer (or get the open one).
  Future<TransferStart> startTransfer() async {
    try {
      final result = await SavingsService.initiateTransfer();
      await fetchAll(silent: true);
      return result;
    } catch (e) {
      return TransferStart(message: e.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// The user says the money arrived. Returns the amount added to the goal.
  Future<double> confirmTransfer(String id) async {
    final added = await SavingsService.confirmTransfer(id);
    await fetchAll(silent: true);
    return added;
  }

  /// The transfer didn't happen — its round-ups go back to waiting.
  Future<void> cancelTransfer(String id) async {
    await SavingsService.cancelTransfer(id);
    await fetchAll(silent: true);
  }

  /// Legacy one-step flow (kept for callers that predate transfers).
  Future<double> sweepPending() async {
    final swept = await SavingsService.sweepPending();
    await fetchAll(silent: true);
    return swept;
  }

  Future<bool> deleteGoal() async {
    final success = await SavingsService.deleteGoal();
    if (success) await fetchAll();
    return success;
  }

  Future<Map<String, dynamic>?> processAllTransactions() async {
    _isProcessing = true;
    notifyListeners();
    try {
      final result = await SavingsService.processAllTransactions();
      await fetchAll();
      return result;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }
}
