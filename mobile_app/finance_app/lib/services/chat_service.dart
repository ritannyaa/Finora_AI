import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

class ChatService {
  static const String _baseUrl = 'http://localhost:8000';

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  /// Send a question to Finora's AI assistant.
  static Future<String> ask(String question) async {
    final response = await http.post(
      Uri.parse('$_baseUrl/ai/chat'),
      headers: _headers,
      body: jsonEncode({
        'question': question,
        'include_profile_context': true,
      }),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return data['answer']?.toString() ?? '';
    }

    final error = jsonDecode(response.body);
    throw Exception(error['detail']?.toString() ?? 'Chat failed');
  }
}
