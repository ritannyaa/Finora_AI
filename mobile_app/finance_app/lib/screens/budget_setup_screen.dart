import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_categories.dart';
import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text.dart';
import '../providers/budget_provider.dart';
import '../models/budget_model.dart';
import '../services/budget_service.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_icon_button.dart';
import '../widgets/finora_ai_icon.dart';

class BudgetSetupScreen extends StatefulWidget {
  /// Opened from the cash-flow card: show the cash-flow settings first.
  final bool focusCashFlow;

  const BudgetSetupScreen({super.key, this.focusCashFlow = false});

  @override
  State<BudgetSetupScreen> createState() => _BudgetSetupScreenState();
}

class _BudgetSetupScreenState extends State<BudgetSetupScreen> {
  final Map<String, TextEditingController> _controllers = {};

  // Every spending category the importer can assign (income and transfers
  // aren't spending, so they can't have a limit).
  final List<String> _categories = AppCategories.slugs
      .where((s) => s != 'income' && s != 'transfers')
      .toList();

  // Limits that existed when the screen opened — clearing one removes it.
  final Map<String, double> _existing = {};

  final _payDay = TextEditingController();
  final _buffer = TextEditingController();
  final _balance = TextEditingController();
  String _initialPayDay = '', _initialBuffer = '', _initialBalance = '';

  bool _showAISuggestion = false;
  bool _usedAi = false;

  @override
  void initState() {
    super.initState();
    for (var cat in _categories) {
      _controllers[cat] = TextEditingController();
    }
    // Editing: start from this month's saved limits and settings.
    final status = context.read<BudgetProvider>().status;
    for (final c in status?.categories ?? const <CategoryBudget>[]) {
      if (_controllers.containsKey(c.category) && c.monthlyLimit > 0) {
        _existing[c.category] = c.monthlyLimit;
        _controllers[c.category]!.text = c.monthlyLimit.toStringAsFixed(0);
      }
    }
    final cf = status?.cashFlow;
    if (cf != null) {
      if (cf.payDaySource == 'profile' && cf.payDay != null) _payDay.text = '${cf.payDay}';
      if (cf.bufferConfigured) _buffer.text = cf.emergencyBuffer.toStringAsFixed(0);
      if (cf.balanceSource == 'manual' && cf.balance != null) {
        _balance.text = cf.balance!.toStringAsFixed(0);
      }
    }
    _initialPayDay = _payDay.text;
    _initialBuffer = _buffer.text;
    _initialBalance = _balance.text;
  }

  @override
  void dispose() {
    for (var c in _controllers.values) {
      c.dispose();
    }
    _payDay.dispose();
    _buffer.dispose();
    _balance.dispose();
    super.dispose();
  }

  void _applyAISuggestion(AIBudgetSuggestion suggestion) {
    setState(() {
      _showAISuggestion = false;
      _usedAi = true;
      for (var cat in _categories) {
        final amount = suggestion.categories[cat];
        if (amount != null) _controllers[cat]!.text = amount.toStringAsFixed(0);
      }
    });
  }

  /// Changed cash-flow fields only; an emptied field clears the setting.
  /// Returns null (and warns) when a value is invalid.
  Map<String, dynamic>? _cashFlowChanges() {
    final out = <String, dynamic>{};
    if (_payDay.text.trim() != _initialPayDay) {
      final t = _payDay.text.trim();
      final v = int.tryParse(t);
      if (t.isNotEmpty && (v == null || v < 1 || v > 31)) {
        AppSnackBar.warning(context, 'Pay day must be a day of the month (1–31)');
        return null;
      }
      out['pay_day'] = t.isEmpty ? null : v;
    }
    if (_buffer.text.trim() != _initialBuffer) {
      final t = _buffer.text.trim();
      final v = double.tryParse(t);
      if (t.isNotEmpty && (v == null || v < 0)) {
        AppSnackBar.warning(context, 'Emergency buffer must be zero or more');
        return null;
      }
      out['emergency_buffer'] = t.isEmpty ? null : v;
    }
    if (_balance.text.trim() != _initialBalance) {
      final t = _balance.text.trim();
      final v = double.tryParse(t);
      if (t.isNotEmpty && v == null) {
        AppSnackBar.warning(context, 'Enter your current balance as a number');
        return null;
      }
      out['manual_balance'] = t.isEmpty ? null : v;
    }
    return out;
  }

  double get _totalBudget {
    double total = 0;
    for (var c in _controllers.values) {
      total += double.tryParse(c.text) ?? 0;
    }
    return total;
  }

  Future<void> _saveBudget() async {
    final budgets = <String, double>{};
    for (var cat in _categories) {
      final text = _controllers[cat]!.text.trim();
      final value = double.tryParse(text);
      if (text.isNotEmpty && (value == null || value < 0)) {
        AppSnackBar.warning(context, 'Enter a valid amount for ${AppCategories.label(cat)}');
        return;
      }
      if ((value ?? 0) > 0) budgets[cat] = value!;
    }
    final removed = _existing.keys.where((c) => !budgets.containsKey(c)).toList();
    final cashFlow = _cashFlowChanges();
    if (cashFlow == null) return;

    if (budgets.isEmpty && removed.isEmpty && cashFlow.isEmpty) {
      AppSnackBar.warning(context, 'Please enter at least one budget amount');
      return;
    }

    final provider = context.read<BudgetProvider>();
    try {
      for (final cat in removed) {
        await BudgetService.deleteCategory(cat);
      }
    } catch (_) {}
    var success = true;
    if (cashFlow.isNotEmpty) {
      success = await provider.saveCashFlowSettings(cashFlow);
    }
    if (success && budgets.isNotEmpty) {
      success = await provider.saveBudget(budgets, isAi: _usedAi);
    } else if (success && removed.isNotEmpty) {
      await provider.fetchStatus();
    }

    if (success && mounted) {
      Navigator.pop(context);
      AppSnackBar.success(
        context,
        budgets.isNotEmpty ? 'Budget saved! ${budgets.length} categories' : 'Saved',
      );
    } else if (mounted) {
      AppSnackBar.error(context, provider.errorMessage ?? 'Failed to save');
    }
  }

  Widget _cashFlowSection() {
    Widget field(String label, String hint, TextEditingController c, {String? prefix, String? help}) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: GlassContainer(
          color: AppColors.info,
          borderRadius: Radii.mdAll,
          blurSigma: 8,
          tintOpacityStart: 0.06,
          tintOpacityEnd: 0.02,
          borderOpacity: 0.10,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: AppText.body.copyWith(fontWeight: FontWeight.w500)),
                    if (help != null) Text(help, style: AppText.caption.copyWith(fontSize: 11)),
                  ],
                ),
              ),
              if (prefix != null)
                Text(prefix, style: const TextStyle(color: AppColors.textSecondary, fontSize: 16)),
              SizedBox(
                width: 100,
                child: TextField(
                  controller: c,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      color: AppColors.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: const TextStyle(color: AppColors.textHint),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Cash flow',
            style: TextStyle(
                color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          'Used for “safe to spend”. Leave blank to let Finora work it out from your transactions.',
          style: AppText.caption,
        ),
        const SizedBox(height: 12),
        field('Pay day', 'auto', _payDay, help: 'Day of the month your salary arrives'),
        field('Emergency buffer', '0', _buffer,
            prefix: '₹', help: 'Money that should never count as spendable'),
        field('Current balance', 'auto', _balance,
            prefix: '₹', help: 'Only if statements/SMS don’t show it'),
      ],
    );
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
                      icon: Icons.arrow_back_ios_new_rounded,
                      iconSize: 16,
                      onTap: () => Navigator.pop(context),
                    ),
                    Spacing.hMd,
                    const Text(
                      'Set Budget',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Consumer<BudgetProvider>(
        builder: (context, provider, _) {
          if (provider.isGeneratingAI) {
            return const _AIGeneratingAnimation();
          }

          if (provider.aiSuggestion != null && _showAISuggestion) {
            return _AISuggestionView(
              suggestion: provider.aiSuggestion!,
              onApply: () => _applyAISuggestion(provider.aiSuggestion!),
              onReject: () {
                provider.clearAISuggestion();
                setState(() => _showAISuggestion = false);
              },
            );
          }

          return Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.focusCashFlow) ...[
                        _cashFlowSection(),
                        const SizedBox(height: 24),
                      ],

                      // AI Generate Button
                      GlassContainer(
                        color: AppColors.primary,
                        borderRadius: Radii.lgAll,
                        blurSigma: 16,
                        tintOpacityStart: 0.20,
                        tintOpacityEnd: 0.06,
                        borderOpacity: 0.2,
                        boxShadow:
                            AppShadows.coloredGlow(AppColors.primary, opacity: 0.10),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const FinoraAiIcon(
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Text(
                                    'Need help? Let AI suggest',
                                    style: TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'AI will create a personalized budget based on your profile',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton(
                                onPressed: () async {
                                  await provider.generateAIBudget();
                                  if (!context.mounted) return;
                                  if (provider.aiSuggestion != null) {
                                    setState(() => _showAISuggestion = true);
                                  } else {
                                    AppSnackBar.error(
                                      context,
                                      provider.errorMessage ??
                                          'AI budget suggestion failed',
                                    );
                                  }
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.textOnPrimary,
                                  foregroundColor: AppColors.primary,
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: const Text(
                                  'Generate AI Budget',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),

                      // Manual Setup
                      const Text(
                        'Or set manually',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),

                      ..._categories.map((cat) => _BudgetInputField(
                        category: cat,
                        controller: _controllers[cat]!,
                        onChanged: (_) => setState(() {}),
                      )),

                      const SizedBox(height: 16),

                      // Total
                      GlassContainer(
                        color: AppColors.primary,
                        borderRadius: Radii.mdAll,
                        blurSigma: 14,
                        tintOpacityStart: 0.12,
                        tintOpacityEnd: 0.04,
                        borderOpacity: 0.25,
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Total Budget',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '₹${_totalBudget.toStringAsFixed(0)}',
                              style: const TextStyle(
                                color: AppColors.primary,
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),

                      if (!widget.focusCashFlow) ...[
                        const SizedBox(height: 24),
                        _cashFlowSection(),
                      ],
                    ],
                  ),
                ),
              ),

              // Save button at bottom
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: ElevatedButton(
                      onPressed: provider.isSaving ? null : _saveBudget,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: AppColors.textOnPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: provider.isSaving
                          ? const CircularProgressIndicator(
                              color: AppColors.textOnPrimary,
                              strokeWidth: 2,
                            )
                          : const Text(
                              'Save Budget',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                  ),
                ),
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

// ============================================
// AI GENERATING ANIMATION
// ============================================
class _AIGeneratingAnimation extends StatefulWidget {
  const _AIGeneratingAnimation();

  @override
  State<_AIGeneratingAnimation> createState() => _AIGeneratingAnimationState();
}

class _AIGeneratingAnimationState extends State<_AIGeneratingAnimation>
    with TickerProviderStateMixin {
  late AnimationController _rotateController;
  late AnimationController _pulseController;
  int _messageIndex = 0;

  final List<String> _messages = [
    'Analyzing your profile...',
    'Calculating optimal amounts...',
    'Generating personalized budget...',
    'Optimizing for your goals...',
  ];

  @override
  void initState() {
    super.initState();
    _rotateController = AnimationController(
      duration: const Duration(seconds: 3),
      vsync: this,
    )..repeat();
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);

    _cycleMessages();
  }

  Future<void> _cycleMessages() async {
    for (int i = 0; i < _messages.length; i++) {
      await Future.delayed(const Duration(milliseconds: 1200));
      if (mounted) setState(() => _messageIndex = i);
    }
  }

  @override
  void dispose() {
    _rotateController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Icon with softly pulsing halo (no rotation)
            AnimatedBuilder(
              animation: _pulseController,
              builder: (context, _) {
                final t = _pulseController.value;
                final haloScale = 1.0 + (t * 0.25);
                final haloOpacity = (1.0 - t) * 0.35;
                return SizedBox(
                  width: 160,
                  height: 160,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Outer halo
                      Transform.scale(
                        scale: haloScale,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColors.primary
                                .withOpacity(haloOpacity),
                          ),
                        ),
                      ),
                      // Solid gradient circle with icon
                      Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: AppColors.primaryGradient,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primary.withOpacity(0.4),
                              blurRadius: 24,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: const FinoraAiIcon(
                          color: Colors.white,
                          size: 40,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 40),
            const Text(
              'Generating your budget',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 22,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.3),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: Text(
                  _messages[_messageIndex],
                  key: ValueKey(_messageIndex),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 32),
            // Slim horizontal progress bar
            const SizedBox(
              width: 200,
              child: LinearProgressIndicator(
                minHeight: 3,
                backgroundColor: AppColors.divider,
                valueColor:
                    AlwaysStoppedAnimation<Color>(AppColors.primary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================
// AI SUGGESTION VIEW
// ============================================
class _AISuggestionView extends StatelessWidget {
  final AIBudgetSuggestion suggestion;
  final VoidCallback onApply;
  final VoidCallback onReject;

  const _AISuggestionView({
    required this.suggestion,
    required this.onApply,
    required this.onReject,
  });

  IconData _icon(String category) =>
      AppCategories.slugs.contains(category) ? AppCategories.icon(category) : Icons.savings;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const GlassContainer(
                  color: AppColors.primary,
                  borderRadius: Radii.lgAll,
                  blurSigma: 16,
                  tintOpacityStart: 0.14,
                  tintOpacityEnd: 0.05,
                  borderOpacity: 0.25,
                  padding: EdgeInsets.all(16),
                  child: Row(
                    children: [
                      FinoraAiIcon(
                        color: AppColors.primary,
                        size: 32,
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'AI Suggested Budget',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Personalized for your profile',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                ...suggestion.categories.entries.map(
                  (e) => _SuggestionRow(
                    icon: _icon(e.key),
                    label: AppCategories.label(e.key),
                    amount: e.value,
                  ),
                ),

                const Divider(color: AppColors.divider, height: 24),

                _SuggestionRow(
                  icon: Icons.savings,
                  label: 'Savings',
                  amount: suggestion.savings,
                  highlight: true,
                ),

                const SizedBox(height: 16),

                GlassContainer(
                  color: AppColors.primary,
                  borderRadius: Radii.mdAll,
                  blurSigma: 10,
                  tintOpacityStart: 0.08,
                  tintOpacityEnd: 0.03,
                  borderOpacity: 0.14,
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Total',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '₹${suggestion.total.toStringAsFixed(0)}',
                        style: const TextStyle(
                          color: AppColors.primary,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                GlassContainer(
                  color: AppColors.warning,
                  borderRadius: Radii.mdAll,
                  blurSigma: 14,
                  tintOpacityStart: 0.10,
                  tintOpacityEnd: 0.03,
                  borderOpacity: 0.16,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.lightbulb_outline,
                              color: AppColors.warning, size: 18),
                          SizedBox(width: 8),
                          Text(
                            'AI Reasoning',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        suggestion.reasoning,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: onReject,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textSecondary,
                      side: const BorderSide(color: AppColors.border),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Text('Try Again'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: onApply,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.textOnPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Text(
                      'Use This Budget',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SuggestionRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final double amount;
  final bool highlight;

  const _SuggestionRow({
    required this.icon,
    required this.label,
    required this.amount,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 24, color: AppColors.primary),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: highlight ? AppColors.primary : AppColors.textPrimary,
                fontSize: 16,
                fontWeight: highlight ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          Text(
            '₹${amount.toStringAsFixed(0)}',
            style: TextStyle(
              color: highlight ? AppColors.primary : AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

class _BudgetInputField extends StatelessWidget {
  final String category;
  final TextEditingController controller;
  final void Function(String)? onChanged;

  const _BudgetInputField({
    required this.category,
    required this.controller,
    this.onChanged,
  });

  IconData get _icon => AppCategories.icon(category);

  @override
  Widget build(BuildContext context) {
    final label = AppCategories.label(category);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassContainer(
        color: AppColors.primary,
        borderRadius: Radii.mdAll,
        blurSigma: 8,
        tintOpacityStart: 0.06,
        tintOpacityEnd: 0.02,
        borderOpacity: 0.10,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          children: [
            Icon(_icon, size: 24, color: AppColors.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const Text(
              '₹',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 16),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 100,
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.right,
                onChanged: onChanged,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
                decoration: const InputDecoration(
                  hintText: '0',
                  hintStyle: TextStyle(color: AppColors.textHint),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
