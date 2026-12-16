import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../widgets/animated_number.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_icon_button.dart';

enum _CalcType { emi, sip, compound, savingsGoal }

class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({super.key});

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  _CalcType _type = _CalcType.emi;

  // EMI
  final _emiAmountCtrl = TextEditingController();
  final _emiRateCtrl = TextEditingController();
  final _emiYearsCtrl = TextEditingController();

  // SIP
  final _sipAmountCtrl = TextEditingController();
  final _sipRateCtrl = TextEditingController();
  final _sipYearsCtrl = TextEditingController();

  // Compound Interest
  final _ciPrincipalCtrl = TextEditingController();
  final _ciRateCtrl = TextEditingController();
  final _ciYearsCtrl = TextEditingController();
  int _ciFrequency = 12; // times compounded per year

  // Savings Goal
  final _sgGoalCtrl = TextEditingController();
  final _sgYearsCtrl = TextEditingController();
  final _sgRateCtrl = TextEditingController();

  @override
  void dispose() {
    _emiAmountCtrl.dispose();
    _emiRateCtrl.dispose();
    _emiYearsCtrl.dispose();
    _sipAmountCtrl.dispose();
    _sipRateCtrl.dispose();
    _sipYearsCtrl.dispose();
    _ciPrincipalCtrl.dispose();
    _ciRateCtrl.dispose();
    _ciYearsCtrl.dispose();
    _sgGoalCtrl.dispose();
    _sgYearsCtrl.dispose();
    _sgRateCtrl.dispose();
    super.dispose();
  }

  double? _num(TextEditingController c) => double.tryParse(c.text.trim());

  // ---- Math ----

  static double _emiMonthly(double principal, double annualRatePct, double years) {
    final n = (years * 12).round();
    if (n <= 0 || principal <= 0) return 0;
    final r = annualRatePct / 12 / 100;
    if (r <= 0) return principal / n;
    final factor = pow(1 + r, n);
    return principal * r * factor / (factor - 1);
  }

  static double _sipFutureValue(double monthly, double annualRatePct, double years) {
    final n = (years * 12).round();
    if (n <= 0 || monthly <= 0) return 0;
    final i = annualRatePct / 12 / 100;
    if (i <= 0) return monthly * n;
    final factor = pow(1 + i, n);
    return monthly * ((factor - 1) / i) * (1 + i);
  }

  static double _compoundAmount(
      double principal, double annualRatePct, double years, int frequency) {
    if (principal <= 0 || years <= 0) return 0;
    final r = annualRatePct / 100;
    return principal * pow(1 + r / frequency, frequency * years);
  }

  static double _requiredMonthly(double goal, double annualRatePct, double years) {
    final n = (years * 12).round();
    if (n <= 0 || goal <= 0) return 0;
    final i = annualRatePct / 12 / 100;
    if (i <= 0) return goal / n;
    final factor = pow(1 + i, n);
    final annuityFactor = ((factor - 1) / i) * (1 + i);
    if (annuityFactor <= 0) return 0;
    return goal / annuityFactor;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: SafeArea(
          bottom: false,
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
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Financial Calculator',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Plan loans, savings, and investments',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                      16, 4, 16, Spacing.navBarClearance(context) + 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _TypeSelectorRow(
                        selected: _type,
                        onSelect: (t) => setState(() => _type = t),
                      ),
                      const SizedBox(height: 20),
                      _buildForm(),
                      const SizedBox(height: 20),
                      _buildResult(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildForm() {
    switch (_type) {
      case _CalcType.emi:
        return _CalcCard(
          children: [
            _CalcField(
              label: 'LOAN AMOUNT',
              controller: _emiAmountCtrl,
              prefix: '₹ ',
              hint: '500000',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'INTEREST RATE (% PER YEAR)',
              controller: _emiRateCtrl,
              suffix: ' %',
              hint: '10',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'TENURE (YEARS)',
              controller: _emiYearsCtrl,
              suffix: ' yrs',
              hint: '5',
              onChanged: () => setState(() {}),
              isLast: true,
            ),
          ],
        );
      case _CalcType.sip:
        return _CalcCard(
          children: [
            _CalcField(
              label: 'MONTHLY INVESTMENT',
              controller: _sipAmountCtrl,
              prefix: '₹ ',
              hint: '5000',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'EXPECTED ANNUAL RETURN (%)',
              controller: _sipRateCtrl,
              suffix: ' %',
              hint: '12',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'TIME PERIOD (YEARS)',
              controller: _sipYearsCtrl,
              suffix: ' yrs',
              hint: '10',
              onChanged: () => setState(() {}),
              isLast: true,
            ),
          ],
        );
      case _CalcType.compound:
        return _CalcCard(
          children: [
            _CalcField(
              label: 'PRINCIPAL',
              controller: _ciPrincipalCtrl,
              prefix: '₹ ',
              hint: '100000',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'ANNUAL INTEREST RATE (%)',
              controller: _ciRateCtrl,
              suffix: ' %',
              hint: '8',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'TIME PERIOD (YEARS)',
              controller: _ciYearsCtrl,
              suffix: ' yrs',
              hint: '5',
              onChanged: () => setState(() {}),
            ),
            _CompoundingFrequencyPicker(
              selected: _ciFrequency,
              onSelect: (f) => setState(() => _ciFrequency = f),
            ),
          ],
        );
      case _CalcType.savingsGoal:
        return _CalcCard(
          children: [
            _CalcField(
              label: 'GOAL AMOUNT',
              controller: _sgGoalCtrl,
              prefix: '₹ ',
              hint: '1000000',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'TIME TO ACHIEVE (YEARS)',
              controller: _sgYearsCtrl,
              suffix: ' yrs',
              hint: '10',
              onChanged: () => setState(() {}),
            ),
            _CalcField(
              label: 'EXPECTED ANNUAL RETURN (%)',
              controller: _sgRateCtrl,
              suffix: ' %',
              hint: '12',
              onChanged: () => setState(() {}),
              isLast: true,
            ),
          ],
        );
    }
  }

  Widget _buildResult() {
    switch (_type) {
      case _CalcType.emi:
        final p = _num(_emiAmountCtrl) ?? 0;
        final r = _num(_emiRateCtrl) ?? 0;
        final y = _num(_emiYearsCtrl) ?? 0;
        if (p <= 0 || y <= 0) return const _ResultPlaceholder();
        final emi = _emiMonthly(p, r, y);
        final total = emi * y * 12;
        final interest = total - p;
        return _ResultCard(
          rows: [
            _ResultRow(label: 'Monthly EMI', value: emi, emphasize: true),
            _ResultRow(label: 'Total Interest', value: interest),
            _ResultRow(label: 'Total Payment', value: total),
          ],
        );
      case _CalcType.sip:
        final p = _num(_sipAmountCtrl) ?? 0;
        final r = _num(_sipRateCtrl) ?? 0;
        final y = _num(_sipYearsCtrl) ?? 0;
        if (p <= 0 || y <= 0) return const _ResultPlaceholder();
        final fv = _sipFutureValue(p, r, y);
        final invested = p * y * 12;
        final gain = fv - invested;
        return _ResultCard(
          rows: [
            _ResultRow(label: 'Maturity Value', value: fv, emphasize: true),
            _ResultRow(label: 'Total Invested', value: invested),
            _ResultRow(label: 'Wealth Gained', value: gain),
          ],
        );
      case _CalcType.compound:
        final p = _num(_ciPrincipalCtrl) ?? 0;
        final r = _num(_ciRateCtrl) ?? 0;
        final y = _num(_ciYearsCtrl) ?? 0;
        if (p <= 0 || y <= 0) return const _ResultPlaceholder();
        final amount = _compoundAmount(p, r, y, _ciFrequency);
        final interest = amount - p;
        return _ResultCard(
          rows: [
            _ResultRow(label: 'Maturity Amount', value: amount, emphasize: true),
            _ResultRow(label: 'Interest Earned', value: interest),
          ],
        );
      case _CalcType.savingsGoal:
        final goal = _num(_sgGoalCtrl) ?? 0;
        final y = _num(_sgYearsCtrl) ?? 0;
        final r = _num(_sgRateCtrl) ?? 0;
        if (goal <= 0 || y <= 0) return const _ResultPlaceholder();
        final monthly = _requiredMonthly(goal, r, y);
        final invested = monthly * y * 12;
        final gain = goal - invested;
        return _ResultCard(
          rows: [
            _ResultRow(label: 'Required Monthly Saving', value: monthly, emphasize: true),
            _ResultRow(label: "You'll Invest", value: invested),
            _ResultRow(label: 'Wealth From Returns', value: gain < 0 ? 0 : gain),
          ],
        );
    }
  }
}

// ==========================================================
// TYPE SELECTOR — horizontal scrollable chips (same pattern as the
// Transactions tab's source filter chips)
// ==========================================================
class _TypeSelectorRow extends StatelessWidget {
  final _CalcType selected;
  final ValueChanged<_CalcType> onSelect;

  const _TypeSelectorRow({required this.selected, required this.onSelect});

  static const _items = [
    (type: _CalcType.emi, label: 'EMI', icon: Icons.account_balance_outlined),
    (type: _CalcType.sip, label: 'SIP', icon: Icons.trending_up_rounded),
    (type: _CalcType.compound, label: 'Compound', icon: Icons.percent_rounded),
    (type: _CalcType.savingsGoal, label: 'Goal', icon: Icons.flag_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < _items.length; i++) ...[
            if (i > 0) Spacing.hSm,
            _TypeChip(
              label: _items[i].label,
              icon: _items[i].icon,
              selected: selected == _items[i].type,
              onTap: () => onSelect(_items[i].type),
            ),
          ],
        ],
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _TypeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: selected ? AppColors.gold : AppColors.textSecondary),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.gold : AppColors.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );

    return PressableScale(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: selected
          ? GlassContainer(
              color: AppColors.gold,
              borderRadius: Radii.pillAll,
              blurSigma: 10,
              tintOpacityStart: 0.20,
              tintOpacityEnd: 0.06,
              borderOpacity: 0.3,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: content,
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: Radii.pillAll,
                border: Border.all(color: AppColors.divider),
              ),
              child: content,
            ),
    );
  }
}

// ==========================================================
// FORM CARD + FIELDS
// ==========================================================
class _CalcCard extends StatelessWidget {
  final List<Widget> children;

  const _CalcCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 12,
      tintOpacityStart: 0.08,
      tintOpacityEnd: 0.03,
      borderOpacity: 0.14,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(children: children),
    );
  }
}

class _CalcField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? prefix;
  final String? suffix;
  final String hint;
  final VoidCallback onChanged;
  final bool isLast;

  const _CalcField({
    required this.label,
    required this.controller,
    this.prefix,
    this.suffix,
    required this.hint,
    required this.onChanged,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 2),
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => onChanged(),
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  prefixText: prefix,
                  suffixText: suffix,
                  prefixStyle: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                  suffixStyle: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14,
                  ),
                  hintText: hint,
                  hintStyle: const TextStyle(color: AppColors.textHint),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                ),
              ),
            ],
          ),
        ),
        if (!isLast) Divider(color: AppColors.divider.withOpacity(0.5), height: 1),
      ],
    );
  }
}

class _CompoundingFrequencyPicker extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelect;

  const _CompoundingFrequencyPicker({required this.selected, required this.onSelect});

  static const _options = [
    (freq: 1, label: 'Yearly'),
    (freq: 2, label: 'Half-Yearly'),
    (freq: 4, label: 'Quarterly'),
    (freq: 12, label: 'Monthly'),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'COMPOUNDING FREQUENCY',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in _options)
                PressableScale(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onSelect(o.freq);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: selected == o.freq
                          ? AppColors.gold.withOpacity(0.18)
                          : AppColors.surface,
                      borderRadius: Radii.pillAll,
                      border: Border.all(
                        color: selected == o.freq ? AppColors.gold : AppColors.border,
                      ),
                    ),
                    child: Text(
                      o.label,
                      style: TextStyle(
                        color: selected == o.freq ? AppColors.gold : AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// RESULT CARD
// ==========================================================
class _ResultPlaceholder extends StatelessWidget {
  const _ResultPlaceholder();

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.gold,
      borderRadius: Radii.lgAll,
      blurSigma: 10,
      tintOpacityStart: 0.06,
      tintOpacityEnd: 0.02,
      borderOpacity: 0.12,
      padding: const EdgeInsets.all(24),
      child: const Center(
        child: Text(
          'Enter values above to see your results',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary),
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final List<_ResultRow> rows;

  const _ResultCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.gold,
      borderRadius: Radii.lgAll,
      blurSigma: 16,
      tintOpacityStart: 0.16,
      tintOpacityEnd: 0.06,
      borderOpacity: 0.20,
      boxShadow: AppShadows.coloredGlow(AppColors.gold, opacity: 0.10),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < rows.length; i++) ...[
            rows[i],
            if (i < rows.length - 1) const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  final String label;
  final double value;
  final bool emphasize;

  const _ResultRow({required this.label, required this.value, this.emphasize = false});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: AppColors.textSecondary,
            fontSize: emphasize ? 13 : 12,
            fontWeight: emphasize ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        AnimatedNumber(
          value: value,
          formatter: (v) => '₹${v.toStringAsFixed(0)}',
          style: TextStyle(
            color: emphasize ? AppColors.gold : AppColors.textPrimary,
            fontSize: emphasize ? 24 : 15,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
