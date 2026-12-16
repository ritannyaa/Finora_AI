import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/savings_model.dart';

class SavingsService {
  static const String _baseUrl = 'http://localhost:8000';

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  static Future<SavingsSummary> getSummary() async {
    final response = await http.get(
      Uri.parse('$_baseUrl/savings/summary'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return SavingsSummary.fromJson(jsonDecode(response.body));
    }
    throw Exception('Failed to get summary: ${response.body}');
  }

  /// FastAPI error detail as text (string, or {code, message}).
  static String _detail(http.Response response) {
    try {
      final d = (jsonDecode(response.body) as Map<String, dynamic>)['detail'];
      if (d is Map) return d['message']?.toString() ?? d.toString();
      if (d != null) return d.toString();
    } catch (_) {}
    return 'Request failed (${response.statusCode})';
  }

  /// `settings` keys: min_transfer_amount, max_monthly_roundup,
  /// low_balance_threshold, reminder_enabled, reminder_weekday.
  /// A key with a null value clears that limit; absent keys are unchanged.
  static Future<bool> createGoal({
    required String goalName,
    required double goalAmount,
    required int roundupLevel,
    String icon = '🎯',
    String? targetDate,
    String? savingsUpiId,
    String savingsUpiName = 'My Savings',
    Map<String, dynamic> settings = const {},
  }) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/savings/goal'),
      headers: _headers,
      body: jsonEncode({
        'goal_name': goalName,
        'goal_amount': goalAmount,
        'roundup_level': roundupLevel,
        'icon': icon,
        if (targetDate != null) 'target_date': targetDate,
        'savings_upi_id': savingsUpiId,
        'savings_upi_name': savingsUpiName,
        ...settings,
      }),
    );
    if (response.statusCode == 200) return true;
    throw Exception(_detail(response));
  }

  static Future<bool> updateGoal({
    String? goalName,
    double? goalAmount,
    int? roundupLevel,
    String? icon,
    String? savingsUpiId,
    String? savingsUpiName,
    Map<String, dynamic> settings = const {},
  }) async {
    final response = await http.put(
      Uri.parse('$_baseUrl/savings/goal'),
      headers: _headers,
      body: jsonEncode({
        if (goalName != null) 'goal_name': goalName,
        if (goalAmount != null) 'goal_amount': goalAmount,
        if (roundupLevel != null) 'roundup_level': roundupLevel,
        if (icon != null) 'icon': icon,
        if (savingsUpiId != null) 'savings_upi_id': savingsUpiId,
        if (savingsUpiName != null) 'savings_upi_name': savingsUpiName,
        ...settings,
      }),
    );
    if (response.statusCode == 200) return true;
    throw Exception(_detail(response));
  }

  static Future<void> setPaused(bool paused) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/savings/${paused ? 'pause' : 'resume'}'),
      headers: _headers,
    );
    if (response.statusCode != 200) throw Exception(_detail(response));
  }

  /// Reserve the waiting round-ups for one transfer. A refusal (below the
  /// minimum, low balance…) comes back as a code + message, not an error.
  static Future<TransferStart> initiateTransfer() async {
    final response = await http.post(
      Uri.parse('$_baseUrl/savings/transfer'),
      headers: _headers,
    );
    Map<String, dynamic> body;
    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      return TransferStart(message: 'Could not start the transfer (${response.statusCode})');
    }
    if (response.statusCode == 200 && body['transfer'] is Map<String, dynamic>) {
      return TransferStart(
        transfer: SavingsTransfer.fromJson(body['transfer'] as Map<String, dynamic>),
        balanceCheck: body['balance_check']?.toString(),
      );
    }
    final detail = body['detail'];
    if (detail is Map) {
      return TransferStart(code: detail['code']?.toString(), message: detail['message']?.toString());
    }
    return TransferStart(message: detail?.toString() ?? 'Could not start the transfer');
  }

  /// Returns the amount added to the goal.
  static Future<double> confirmTransfer(String id) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/savings/transfer/$id/confirm'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return (data['swept_amount'] as num?)?.toDouble() ?? 0;
    }
    throw Exception(_detail(response));
  }

  static Future<void> cancelTransfer(String id) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/savings/transfer/$id/cancel'),
      headers: _headers,
    );
    if (response.statusCode != 200) throw Exception(_detail(response));
  }

  static Future<double> sweepPending() async {
    final response = await http.post(
      Uri.parse('$_baseUrl/savings/sweep'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return (data['swept_amount'] as num?)?.toDouble() ?? 0;
    }
    throw Exception('Sweep failed: ${response.body}');
  }

  static Future<bool> deleteGoal() async {
    final response = await http.delete(
      Uri.parse('$_baseUrl/savings/goal'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  static Future<Map<String, dynamic>> processAllTransactions() async {
    final response = await http.post(
      Uri.parse('$_baseUrl/savings/process-all'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    }
    throw Exception('Process failed: ${response.body}');
  }

  static Future<List<RoundUp>> getHistory({int limit = 20}) async {
    final response = await http.get(
      Uri.parse('$_baseUrl/savings/history?limit=$limit'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final list = data['roundups'] as List<dynamic>;
      return list
          .map((r) => RoundUp.fromJson(r as Map<String, dynamic>))
          .toList();
    }
    throw Exception('History failed: ${response.body}');
  }
}
