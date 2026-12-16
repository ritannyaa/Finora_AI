import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/budget_model.dart';

class BudgetService {
  // CHANGE THIS for Android emulator: 'http://10.0.2.2:8000'
  static const String _baseUrl = 'http://localhost:8000';

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  /// Get full budget status with progress
  static Future<BudgetStatus> getStatus() async {
    final response = await http.get(
      Uri.parse('$_baseUrl/budget/status'),
      headers: _headers,
    );

    if (response.statusCode == 200) {
      return BudgetStatus.fromJson(jsonDecode(response.body));
    } else {
      throw Exception('Failed to load budget: ${response.body}');
    }
  }
/// Save budgets
  static Future<bool> save({
    required Map<String, double> budgets,
    bool isAiSuggested = false,
  }) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/budget/save'),
      headers: _headers,
      body: jsonEncode({
        'budgets': budgets,
        'is_ai_suggested': isAiSuggested,
      }),
    );
    if (response.statusCode == 200) return true;

    String detail = response.body;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {
      // Body wasn't JSON — fall back to the raw text above.
    }
    throw Exception(detail);
  }


  /// Get AI-suggested budget — fetches profile first, sends explicit values
  static Future<AIBudgetSuggestion> getAISuggestion() async {
    // First, fetch user profile from Supabase directly
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      throw Exception('Not logged in');
    }

    final profileResponse = await Supabase.instance.client
        .from('user_profiles')
        .select()
        .eq('id', user.id)
        .single();

    final monthlyIncome = (profileResponse['monthly_income'] as num?)?.toDouble() ?? 0;
    final lifestyle = profileResponse['lifestyle']?.toString() ?? 'working';
    final locationType = profileResponse['location_type']?.toString() ?? 'metro';
    final goals = List<String>.from(profileResponse['goals'] ?? []);

    if (monthlyIncome <= 0) {
      throw Exception('Please complete onboarding first (set your income)');
    }

    // Now call AI with explicit values
    final response = await http.post(
      Uri.parse('$_baseUrl/budget/ai-suggest'),
      headers: _headers,
      body: jsonEncode({
        'monthly_income': monthlyIncome,
        'lifestyle': lifestyle,
        'location_type': locationType,
        'goals': goals,
      }),
    );

    if (response.statusCode == 200) {
      return AIBudgetSuggestion.fromJson(jsonDecode(response.body));
    } else {
      throw Exception('AI suggestion failed: ${response.body}');
    }
  }

  /// Cash-flow settings. Only keys present in [fields] are changed; a null
  /// value clears that setting (pay_day, emergency_buffer, manual_balance).
  static Future<void> updateSettings(Map<String, dynamic> fields) async {
    final response = await http
        .put(
          Uri.parse('$_baseUrl/budget/settings'),
          headers: _headers,
          body: jsonEncode(fields),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 200) return;
    String detail = response.body;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  /// Delete a category budget
  static Future<bool> deleteCategory(String category) async {
    final response = await http.delete(
      Uri.parse('$_baseUrl/budget/$category'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }
}
