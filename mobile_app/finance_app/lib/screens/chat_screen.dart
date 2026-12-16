import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../providers/chat_provider.dart';
import '../widgets/glass_container.dart';
import '../widgets/finora_ai_icon.dart';
import '../widgets/glass_icon_button.dart';

class _Prompt {
  final IconData icon;
  final String text;
  const _Prompt(this.icon, this.text);
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  static const List<_Prompt> _prompts = [
    _Prompt(Icons.savings_outlined, 'How can I save more?'),
    _Prompt(Icons.account_balance_wallet_outlined, 'Is my budget realistic?'),
    _Prompt(Icons.shield_outlined, 'How much emergency fund do I need?'),
    _Prompt(Icons.autorenew, 'Should I cancel any subscriptions?'),
  ];

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent + 120,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _handleSend(String text) async {
    final message = text.trim();
    if (message.isEmpty) return;
    _controller.clear();
    await context.read<ChatProvider>().send(message);
    _scrollToEnd();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      onTap: () => Navigator.pop(context),
                    ),
                    Spacing.hMd,
                    Container(
                      width: 32,
                      height: 32,
                      decoration: const BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        shape: BoxShape.circle,
                      ),
                      child: const FinoraAiIcon(
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                    Spacing.hSm,
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Finance Assistant',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Powered by AI',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.refresh_rounded,
                      onTap: () => context.read<ChatProvider>().clear(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Consumer<ChatProvider>(
                  builder: (context, chat, _) {
                    _scrollToEnd();
                    return Column(
                      children: [
                        Expanded(
                          child: chat.messages.isEmpty
                              ? _WelcomeState(
                                  prompts: _prompts,
                                  onTap: _handleSend,
                                )
                              : ListView.builder(
                                  controller: _scrollController,
                                  padding: const EdgeInsets.fromLTRB(
                                      16, 12, 16, 12),
                                  itemCount: chat.messages.length +
                                      (chat.isSending ? 1 : 0),
                                  itemBuilder: (context, index) {
                                    if (index == chat.messages.length &&
                                        chat.isSending) {
                                      return const _TypingBubble();
                                    }
                                    return _MessageBubble(
                                        message: chat.messages[index]);
                                  },
                                ),
                        ),
                        if (chat.messages.isNotEmpty &&
                            chat.messages.length <= 1)
                          _SuggestionChips(
                            prompts: _prompts,
                            onTap: _handleSend,
                          ),
                        _InputBar(
                          controller: _controller,
                          isSending: chat.isSending,
                          onSend: _handleSend,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==========================================================
// WELCOME STATE — shown before the first message
// ==========================================================
class _WelcomeState extends StatelessWidget {
  final List<_Prompt> prompts;
  final ValueChanged<String> onTap;

  const _WelcomeState({required this.prompts, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              shape: BoxShape.circle,
              boxShadow:
                  AppShadows.coloredGlow(AppColors.primary, opacity: 0.3),
            ),
            child: const FinoraAiIcon(color: Colors.white, size: 32),
          ),
          const SizedBox(height: 20),
          const Text(
            'Ask me anything about\nyour finances',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.bold,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'I can see your transactions, budget, and savings\nto give personalized advice.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 28),
          for (int i = 0; i < prompts.length; i += 2) ...[
            Row(
              children: [
                Expanded(child: _PromptCard(prompt: prompts[i], onTap: onTap)),
                if (i + 1 < prompts.length) ...[
                  Spacing.hMd,
                  Expanded(
                      child:
                          _PromptCard(prompt: prompts[i + 1], onTap: onTap)),
                ],
              ],
            ),
            if (i + 2 < prompts.length) Spacing.vMd,
          ],
        ],
      ),
    );
  }
}

class _PromptCard extends StatelessWidget {
  final _Prompt prompt;
  final ValueChanged<String> onTap;

  const _PromptCard({required this.prompt, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () => onTap(prompt.text),
      child: GlassContainer(
        color: AppColors.primary,
        borderRadius: Radii.lgAll,
        blurSigma: 12,
        tintOpacityStart: 0.10,
        tintOpacityEnd: 0.03,
        borderOpacity: 0.16,
        padding: const EdgeInsets.all(14),
        child: SizedBox(
          height: 92,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(prompt.icon, color: AppColors.primary, size: 20),
              Text(
                prompt.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==========================================================
// MESSAGE BUBBLE — user stays solid ("mine"), AI is glass
// (a machine's words, ethereal) — a deliberate role cue, not
// just decoration.
// ==========================================================
class _MessageBubble extends StatelessWidget {
  final ChatMessage message;

  const _MessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == ChatRole.user;
    final bubbleRadius = BorderRadius.only(
      topLeft: const Radius.circular(16),
      topRight: const Radius.circular(16),
      bottomLeft: Radius.circular(isUser ? 16 : 4),
      bottomRight: Radius.circular(isUser ? 4 : 16),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            Container(
              width: 30,
              height: 30,
              decoration: const BoxDecoration(
                gradient: AppColors.primaryGradient,
                shape: BoxShape.circle,
              ),
              child: const FinoraAiIcon(
                color: Colors.white,
                size: 16,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: isUser
                ? Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: bubbleRadius,
                    ),
                    child: Text(
                      message.text,
                      style: const TextStyle(
                        color: AppColors.textOnPrimary,
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  )
                : GlassContainer(
                    color: AppColors.primary,
                    borderRadius: bubbleRadius,
                    blurSigma: 10,
                    tintOpacityStart: 0.08,
                    tintOpacityEnd: 0.03,
                    borderOpacity: 0.12,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    child: Text(
                      message.text,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// TYPING INDICATOR
// ==========================================================
class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              gradient: AppColors.primaryGradient,
              shape: BoxShape.circle,
            ),
            child: const FinoraAiIcon(
              color: Colors.white,
              size: 16,
            ),
          ),
          const SizedBox(width: 8),
          GlassContainer(
            color: AppColors.primary,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomRight: Radius.circular(16),
              bottomLeft: Radius.circular(4),
            ),
            blurSigma: 10,
            tintOpacityStart: 0.08,
            tintOpacityEnd: 0.03,
            borderOpacity: 0.12,
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(3, (i) {
                    final progress = (_controller.value + i * 0.2) % 1.0;
                    final opacity = (progress < 0.5)
                        ? progress * 2
                        : (1 - progress) * 2;
                    return Padding(
                      padding: EdgeInsets.only(right: i < 2 ? 4 : 0),
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: AppColors.primary
                              .withOpacity(0.3 + opacity * 0.7),
                          shape: BoxShape.circle,
                        ),
                      ),
                    );
                  }),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// SUGGESTION CHIPS — compact strip once the conversation
// has started (the full prompt grid only shows pre-first-message)
// ==========================================================
class _SuggestionChips extends StatelessWidget {
  final List<_Prompt> prompts;
  final ValueChanged<String> onTap;

  const _SuggestionChips({
    required this.prompts,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: prompts
              .map((p) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: PressableScale(
                      onTap: () => onTap(p.text),
                      child: GlassContainer(
                        color: AppColors.primary,
                        borderRadius: Radii.pillAll,
                        blurSigma: 10,
                        tintOpacityStart: 0.14,
                        tintOpacityEnd: 0.05,
                        borderOpacity: 0.25,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(p.icon, size: 13, color: AppColors.primary),
                            const SizedBox(width: 6),
                            Text(
                              p.text,
                              style: const TextStyle(
                                color: AppColors.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ))
              .toList(),
        ),
      ),
    );
  }
}

// ==========================================================
// INPUT BAR — frosted floating dock
// ==========================================================
class _InputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool isSending;
  final ValueChanged<String> onSend;

  const _InputBar({
    required this.controller,
    required this.isSending,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: AppColors.background,
          border: Border(
            top: BorderSide(
              color: AppColors.divider.withOpacity(0.6),
              width: 1,
            ),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                constraints: const BoxConstraints(maxHeight: 120),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 4,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Ask about your finances...',
                    hintStyle: TextStyle(
                      color: AppColors.textHint,
                      fontSize: 14,
                    ),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                  onSubmitted: isSending ? null : onSend,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _SendButton(
              enabled: !isSending,
              onTap: () => onSend(controller.text),
            ),
          ],
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  final bool enabled;
  final VoidCallback onTap;

  const _SendButton({required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          gradient: enabled ? AppColors.primaryGradient : null,
          color: enabled ? null : AppColors.divider,
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.arrow_upward_rounded,
          color: enabled ? Colors.white : AppColors.textSecondary,
          size: 22,
        ),
      ),
    );
  }
}
