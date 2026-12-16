import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Receipt Scanner Service v2 — Uses Groq Vision API
/// Sends image directly to backend, gets structured data back.
class ReceiptService {
  static const String _baseUrl = 'http://localhost:8000';

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  /// Send image to backend AI (Groq Vision) for full processing
  static Future<Map<String, dynamic>> parseReceiptImage(File imageFile) async {
    // Read image and convert to base64
    final bytes = await imageFile.readAsBytes();
    final base64Image = base64Encode(bytes);

    // Check size (keep uploads reasonably small)
    if (base64Image.length > 4 * 1024 * 1024) {
      throw Exception('Image too large. Please use a smaller photo.');
    }

    final response = await http.post(
      Uri.parse('$_baseUrl/receipts/parse-image'),
      headers: _headers,
      body: jsonEncode({'base64_image': base64Image}),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    }

    final error = jsonDecode(response.body);
    throw Exception(error['detail'] ?? 'Parse failed');
  }

  /// Save parsed receipt as transaction + trigger round-up
  static Future<Map<String, dynamic>> saveReceipt({
    required String merchant,
    required double amount,
    required String date,
    bool triggerRoundup = true,
  }) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/receipts/save'),
      headers: _headers,
      body: jsonEncode({
        'merchant': merchant,
        'amount': amount,
        'date': date,
        'trigger_roundup': triggerRoundup,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    }

    final error = jsonDecode(response.body);
    throw Exception(error['detail'] ?? 'Save failed');
  }
}
