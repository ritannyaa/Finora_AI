import 'package:flutter/material.dart';
import '../models/subscription_model.dart';
import '../services/subscription_service.dart';

enum SubLoadState { initial, loading, loaded, error }

class SubscriptionProvider extends ChangeNotifier {
  List<SubscriptionModel> _subscriptions = [];
  SubscriptionSavings _savings = const SubscriptionSavings();
  SubLoadState _state = SubLoadState.initial;
  String? _errorMessage;
  bool _detecting = false;
  bool _showCancelled = false;
  bool _showDismissed = false;

  List<SubscriptionModel> get subscriptions => _subscriptions;
  SubscriptionSavings get savings => _savings;
  SubLoadState get state => _state;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _state == SubLoadState.loading;
  bool get isDetecting => _detecting;
  bool get showCancelled => _showCancelled;
  bool get showDismissed => _showDismissed;

  List<SubscriptionModel> get activeSubscriptions => _subscriptions
      .where((s) => !s.isCancelled && !s.isDismissed && !s.needsConfirmation)
      .toList();

  /// Marked "not a subscription". Kept so a mistake can be undone.
  List<SubscriptionModel> get dismissedSubscriptions =>
      _subscriptions.where((s) => s.isDismissed).toList();

  /// Detections the user hasn't confirmed yet (low confidence).
  List<SubscriptionModel> get unconfirmedSubscriptions =>
      _subscriptions.where((s) => s.needsConfirmation).toList();

  List<SubscriptionModel> get cancelledSubscriptions =>
      _subscriptions.where((s) => s.isCancelled && !s.isDismissed).toList();

  void toggleShowCancelled() {
    _showCancelled = !_showCancelled;
    notifyListeners();
  }

  void toggleShowDismissed() {
    _showDismissed = !_showDismissed;
    notifyListeners();
  }

  /// `silent` refreshes without the loading skeleton, so the card the user
  /// just tapped stays on screen and can show its result.
  Future<void> fetchAll({bool silent = false}) async {
    if (!silent) _state = SubLoadState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      final results = await Future.wait([
        SubscriptionService.listSubscriptions(includeCancelled: true, includeDismissed: true),
        SubscriptionService.getSavings(),
      ]);
      _subscriptions = results[0] as List<SubscriptionModel>;
      _savings = results[1] as SubscriptionSavings;
      _state = SubLoadState.loaded;
    } catch (e) {
      _errorMessage = e.toString();
      _state = SubLoadState.error;
    }
    notifyListeners();
  }

  Future<void> detectSubscriptions() async {
    _detecting = true;
    notifyListeners();
    try {
      await SubscriptionService.detectSubscriptions();
      await fetchAll();
    } catch (e) {
      _errorMessage = e.toString();
    }
    _detecting = false;
    notifyListeners();
  }

  Future<bool> cancelSubscription(String id) async {
    final success = await SubscriptionService.cancelSubscription(id);
    if (success) await fetchAll(silent: true);
    return success;
  }

  Future<bool> confirmSubscription(String id) async {
    final success = await SubscriptionService.confirmSubscription(id);
    if (success) await fetchAll(silent: true);
    return success;
  }

  Future<bool> dismissSubscription(String id) async {
    final success = await SubscriptionService.dismissSubscription(id);
    if (success) await fetchAll(silent: true);
    return success;
  }

  Future<bool> restoreSubscription(String id) async {
    final success = await SubscriptionService.restoreSubscription(id);
    if (success) await fetchAll(silent: true);
    return success;
  }

  Future<Map<String, dynamic>?> getAIVerdict(String id) async {
    final result = await SubscriptionService.getAIVerdict(id);
    if (result != null) await fetchAll(silent: true);
    return result;
  }
}
