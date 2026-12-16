import 'package:flutter/material.dart';

import '../models/agent_models.dart';
import '../models/cash_flow_forecast_model.dart';
import '../models/financial_alert_model.dart';
import '../services/api_service.dart';
import '../services/intelligence_service.dart';
import '../services/notification_service.dart';

enum IntelLoadState { initial, loading, loaded, error }

/// Cash-flow forecast, proactive insights and the alerts inbox.
/// Each section loads independently, so one failing (e.g. migration not
/// applied yet) never blanks the others.
class IntelligenceProvider extends ChangeNotifier {
  CashFlowForecast? _forecast;
  String? _forecastError;
  List<AgentInsight> _insights = [];
  String? _insightsError;
  List<FinancialAlert> _alerts = [];
  String? _alertsError;
  int _unread = 0;
  String? _outlookMessage;
  String? _outlookStatus;
  IntelLoadState _state = IntelLoadState.initial;

  CashFlowForecast? get forecast => _forecast;
  String? get forecastError => _forecastError;
  List<AgentInsight> get insights => _insights;
  String? get insightsError => _insightsError;
  List<FinancialAlert> get alerts => _alerts;
  String? get alertsError => _alertsError;
  int get unreadCount => _unread;

  /// One-line cash-flow outlook (a prediction) returned with the insights.
  String? get outlookMessage => _outlookMessage;
  String? get outlookStatus => _outlookStatus;
  bool get isLoading => _state == IntelLoadState.loading;
  bool get hasLoaded => _state == IntelLoadState.loaded;

  AgentInsight? get topInsight => _insights.isEmpty ? null : _insights.first;

  /// Light refresh for the dashboard: insights + unread badge.
  Future<void> fetchSummary() async {
    await Future.wait([_loadInsights(), _loadUnread()]);
    notifyListeners();
  }

  /// Everything the Intelligence hub shows. Scans for new unusual spending first.
  Future<void> fetchAll() async {
    _state = IntelLoadState.loading;
    notifyListeners();
    try {
      await IntelligenceService.scan();
    } catch (_) {
      // scan is best-effort; listing alerts below reports real problems
    }
    await Future.wait([_loadForecast(), _loadInsights(), _loadAlerts(), _loadUnread()]);
    _state = IntelLoadState.loaded;
    notifyListeners();
    _notifyHighSeverity();
  }

  Future<void> refreshForecast({int? horizonDays}) async {
    await _loadForecast(horizonDays: horizonDays);
    notifyListeners();
  }

  Future<void> refreshAlerts() async {
    await Future.wait([_loadAlerts(), _loadUnread()]);
    notifyListeners();
  }

  Future<void> _loadForecast({int? horizonDays}) async {
    try {
      _forecast = await IntelligenceService.getForecast(horizonDays: horizonDays);
      _forecastError = null;
    } on ApiException catch (e) {
      _forecastError = e.message;
    } catch (e) {
      _forecastError = 'Could not load the forecast.';
    }
  }

  Future<void> _loadInsights() async {
    try {
      final r = await IntelligenceService.getInsights();
      _insights = r.insights;
      _outlookMessage = r.forecastMessage;
      _outlookStatus = r.forecastStatus;
      _insightsError = null;
    } on ApiException catch (e) {
      _insightsError = e.message;
    } catch (e) {
      _insightsError = 'Could not load insights.';
    }
  }

  Future<void> _loadAlerts() async {
    try {
      _alerts = await IntelligenceService.getAlerts();
      _alertsError = null;
    } on ApiException catch (e) {
      _alertsError = e.message;
    } catch (e) {
      _alertsError = 'Could not load alerts.';
    }
  }

  Future<void> _loadUnread() async {
    try {
      _unread = await IntelligenceService.unreadCount();
    } catch (_) {
      // keep the last known badge
    }
  }

  void _notifyHighSeverity() {
    for (final a in _alerts.where((a) => a.isNew && a.severity == 'high')) {
      NotificationService.showFinancialAlert(id: a.id, title: a.title, body: a.message);
    }
  }

  /// action: seen | dismiss | expected
  Future<void> updateAlert(FinancialAlert alert, String action) async {
    await IntelligenceService.setAlertStatus(alert.id, action);
    if (action == 'seen') {
      _alerts = _alerts
          .map((a) => a.id == alert.id
              ? FinancialAlert.fromJson({
                  'id': a.id, 'kind': a.kind, 'type': a.type, 'severity': a.severity,
                  'confidence': a.confidence, 'title': a.title, 'message': a.message,
                  'evidence': a.evidence, 'status': 'seen',
                  'created_at': a.createdAt?.toIso8601String(), 'transaction_id': a.transactionId,
                })
              : a)
          .toList();
    } else {
      _alerts = _alerts.where((a) => a.id != alert.id).toList();
      _insights = _insights.where((i) => i.id != alert.id).toList();
    }
    await _loadUnread();
    notifyListeners();
  }

  Future<void> dismissInsight(AgentInsight insight) async {
    if (insight.id == null) {
      _insights = _insights.where((i) => i != insight).toList();
      notifyListeners();
      return;
    }
    await IntelligenceService.setAlertStatus(insight.id!, 'dismiss');
    _insights = _insights.where((i) => i.id != insight.id).toList();
    await _loadUnread();
    notifyListeners();
  }

  Future<void> markAllSeen() async {
    await IntelligenceService.markAllSeen();
    await refreshAlerts();
  }

  void clear() {
    _forecast = null;
    _insights = [];
    _alerts = [];
    _unread = 0;
    _state = IntelLoadState.initial;
    notifyListeners();
  }
}
