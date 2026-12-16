import 'package:flutter/material.dart';
import '../models/health_score_model.dart';
import '../services/api_service.dart';

enum InsightsLoadState { initial, loading, loaded, error }

class InsightsProvider extends ChangeNotifier {
  HealthScoreModel? _healthScore;
  List<dynamic> _subscriptions = [];
  Map<String, dynamic> _summary = {};
  InsightsLoadState _state = InsightsLoadState.initial;
  String? _errorMessage;

  HealthScoreModel? get healthScore => _healthScore;
  List<dynamic> get subscriptions => _subscriptions;
  Map<String, dynamic> get summary => _summary;
  InsightsLoadState get state => _state;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _state == InsightsLoadState.loading;
  bool get hasError => _state == InsightsLoadState.error;

  Future<void> fetchAllInsights() async {
    _state = InsightsLoadState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      final results = await Future.wait([
        ApiService.getHealthScore(),
        ApiService.getSubscriptions(),
        ApiService.getSummary(),
      ]);

      _healthScore = results[0] as HealthScoreModel;
      _subscriptions = results[1] as List<dynamic>;
      _summary = results[2] as Map<String, dynamic>;
      _state = InsightsLoadState.loaded;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _state = InsightsLoadState.error;
    } catch (e) {
      _errorMessage = 'Failed to load insights: $e';
      _state = InsightsLoadState.error;
    }

    notifyListeners();
  }
}
