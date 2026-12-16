import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/subscription_model.dart';

class SubscriptionService {
  static const String _baseUrl = 'http://localhost:8000';

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  /// Auto-detect subscriptions from transactions
  static Future<int> detectSubscriptions() async {
    final response = await http.post(
      Uri.parse('$_baseUrl/subscriptions/detect'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return (data['count'] as num?)?.toInt() ?? 0;
    }
    throw Exception('Detection failed: ${response.body}');
  }

  /// List all subscriptions
  static Future<List<SubscriptionModel>> listSubscriptions({
    bool includeCancelled = false,
    bool includeDismissed = false,
  }) async {
    final response = await http.get(
      Uri.parse(
        '$_baseUrl/subscriptions/list?include_cancelled=$includeCancelled'
        '&include_dismissed=$includeDismissed',
      ),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final list = data['subscriptions'] as List<dynamic>;
      return list
          .map((s) => SubscriptionModel.fromJson(s as Map<String, dynamic>))
          .toList();
    }
    throw Exception('List failed: ${response.body}');
  }

  /// Get savings summary
  static Future<SubscriptionSavings> getSavings() async {
    final response = await http.get(
      Uri.parse('$_baseUrl/subscriptions/savings'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return SubscriptionSavings.fromJson(jsonDecode(response.body));
    }
    throw Exception('Savings failed: ${response.body}');
  }

  /// Cancel a subscription
  static Future<bool> cancelSubscription(String id) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/subscriptions/$id/cancel'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  /// Restore a cancelled subscription
  static Future<bool> restoreSubscription(String id) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/subscriptions/$id/restore'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  /// User confirms a detection is a real subscription / bill.
  static Future<bool> confirmSubscription(String id) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/subscriptions/$id/confirm'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  /// User says a detection is not a subscription (repeat purchase etc.).
  /// It is hidden and never re-created by later scans.
  static Future<bool> dismissSubscription(String id) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/subscriptions/$id/dismiss'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  /// Get AI verdict
  static Future<Map<String, dynamic>?> getAIVerdict(String id) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/subscriptions/$id/ai-verdict'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    }
    return null;
  }

  /// Register FCM token for notifications
  static Future<bool> registerFCMToken({
    required String fcmToken,
    required String deviceType,
  }) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/subscriptions/fcm/register'),
      headers: _headers,
      body: jsonEncode({
        'fcm_token': fcmToken,
        'device_type': deviceType,
      }),
    );
    return response.statusCode == 200;
  }
}
