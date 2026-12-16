import 'package:flutter/foundation.dart';
import '../services/chat_service.dart';

enum ChatRole { user, assistant }

class ChatMessage {
  final ChatRole role;
  final String text;
  final DateTime createdAt;

  const ChatMessage({
    required this.role,
    required this.text,
    required this.createdAt,
  });
}

class ChatProvider extends ChangeNotifier {
  final List<ChatMessage> _messages = [
    ChatMessage(
      role: ChatRole.assistant,
      text:
          "Hi! I'm your Finance Assistant. Ask me anything about budgeting, saving, or your goals.",
      createdAt: DateTime.now(),
    ),
  ];
  bool _isSending = false;
  String? _errorMessage;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  bool get isSending => _isSending;
  String? get errorMessage => _errorMessage;

  Future<void> send(String question) async {
    final trimmed = question.trim();
    if (trimmed.isEmpty || _isSending) return;

    _messages.add(ChatMessage(
      role: ChatRole.user,
      text: trimmed,
      createdAt: DateTime.now(),
    ));
    _isSending = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final answer = await ChatService.ask(trimmed);
      _messages.add(ChatMessage(
        role: ChatRole.assistant,
        text: answer.isEmpty
            ? "I couldn't come up with an answer this time. Try rephrasing?"
            : answer,
        createdAt: DateTime.now(),
      ));
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      _messages.add(ChatMessage(
        role: ChatRole.assistant,
        text:
            "Something went wrong. Please check your connection and try again.",
        createdAt: DateTime.now(),
      ));
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  void clear() {
    _messages
      ..clear()
      ..add(ChatMessage(
        role: ChatRole.assistant,
        text:
            "Hi! I'm your Finance Assistant. Ask me anything about budgeting, saving, or your goals.",
        createdAt: DateTime.now(),
      ));
    _errorMessage = null;
    notifyListeners();
  }
}
