import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_text.dart';
import '../../models/agent_models.dart';
import '../../providers/goals_provider.dart';
import '../../services/api_service.dart';
import '../../services/intelligence_service.dart';
import '../../widgets/intelligence_widgets.dart';
import '../../widgets/finora_ai_icon.dart';

/// "What if…" simulator. Every result is hypothetical: the server works on a
/// copy of the user's data and never changes transactions, budgets or goals.
class WhatIfScreen extends StatefulWidget {
  /// Optional question to run as soon as the screen opens.
  final String? initialQuestion;

  const WhatIfScreen({super.key, this.initialQuestion});

  @override
  State<WhatIfScreen> createState() => _WhatIfScreenState();
}

const _presets = <String>[
  'Can I afford a ₹50,000 phone?',
  'What if I spend ₹5,000 more every month?',
  'What if I save ₹2,000 more every month?',
];

const _maxAmount = 100000000.0; // ₹10 crore, same cap as the server

class _WhatIfScreenState extends State<WhatIfScreen> {
  final _question = TextEditingController();
  final _amount = TextEditingController();
  final _label = TextEditingController();
  String _type = 'one_time_purchase';
  DateTime? _date;
  String? _goalId;

  bool _busy = false;
  String? _error;
  SimulationResult? _result;
  String? _asked; // what the current result answers

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final goals = context.read<GoalsProvider>();
      if (goals.goals.isEmpty) goals.fetchGoals();
      final q = widget.initialQuestion;
      if (q != null && q.trim().length >= 3) {
        _question.text = q;
        _ask();
      }
    });
  }

  @override
  void dispose() {
    _question.dispose();
    _amount.dispose();
    _label.dispose();
    super.dispose();
  }

  Future<void> _run(Future<SimulationResult> Function() call, String asked) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await call();
      if (!mounted) return;
      setState(() {
        _result = r;
        _asked = asked;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not run the simulation. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _ask([String? preset]) {
    if (preset != null) _question.text = preset;
    final q = _question.text.trim();
    if (q.length < 3) {
      setState(() => _error = 'Type a question, e.g. "Can I afford a ₹50,000 phone?"');
      return;
    }
    _run(() => IntelligenceService.ask(q), q);
  }

  void _simulate() {
    final amount = double.tryParse(_amount.text.replaceAll(',', '').trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount greater than zero.');
      return;
    }
    if (amount > _maxAmount) {
      setState(() => _error = 'That amount is larger than Finora can simulate (₹10 crore).');
      return;
    }
    final label = _label.text.trim();
    final asked = switch (_type) {
      'one_time_purchase' => 'Buy ${label.isEmpty ? 'something' : label} for ${formatInr(amount)}',
      'recurring_spend' => 'Spend ${formatInr(amount)} more every month',
      _ => 'Save ${formatInr(amount)} more every month',
    };
    _run(
      () => IntelligenceService.simulate(
        type: _type,
        amount: amount,
        date: _type == 'one_time_purchase' ? _date : null,
        label: _type == 'one_time_purchase' ? label : null,
        goalId: _type == 'increase_savings' ? _goalId : null,
      ),
      asked,
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 90)),
      helpText: 'When would you buy it?',
    );
    if (picked != null) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    return IntelScaffold(
      header: const IntelHeader(title: 'What if…', subtitle: 'Test a decision before you make it'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xxxl),
        children: [
          _askCard(),
          Spacing.vLg,
          _builderCard(),
          Spacing.vLg,
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Spacing.xl),
              child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
            )
          else if (_error != null)
            InlineNotice(message: _error!, icon: Icons.error_outline_rounded, color: AppColors.error)
          else if (_result != null)
            _result!.understood
                ? _ResultView(result: _result!, asked: _asked)
                : InlineNotice(
                    message: _result!.clarification ?? 'Could you rephrase that with an amount?',
                    icon: Icons.help_outline_rounded,
                    color: AppColors.warning,
                  ),
        ],
      ),
    );
  }

  Widget _askCard() {
    return IntelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const FinoraAiIcon(color: AppColors.primaryLight, size: 18),
              Spacing.hSm,
              Expanded(child: Text('Ask Finora', style: AppText.title)),
            ],
          ),
          Spacing.vSm,
          TextField(
            controller: _question,
            maxLength: 500,
            minLines: 1,
            maxLines: 3,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _ask(),
            style: AppText.body,
            decoration: _dec('Your question', 'e.g. Can I afford a ₹60,000 laptop?').copyWith(
              suffixIcon: IconButton(
                tooltip: 'Ask',
                icon: const Icon(Icons.send_rounded, color: AppColors.primary),
                onPressed: _busy ? null : () => _ask(),
              ),
            ),
          ),
          Spacing.vSm,
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              for (final p in _presets)
                ActionChip(
                  label: Text(p),
                  onPressed: _busy ? null : () => _ask(p),
                  backgroundColor: AppColors.surface,
                  labelStyle: AppText.caption.copyWith(color: AppColors.textPrimary),
                  side: const BorderSide(color: AppColors.border),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _builderCard() {
    final goals = context.watch<GoalsProvider>().activeGoals;
    return IntelCard(
      color: AppColors.info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Or build a scenario', style: AppText.title),
          Spacing.vMd,
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'one_time_purchase', label: Text('Buy once'), icon: Icon(Icons.shopping_bag_outlined)),
                ButtonSegment(value: 'recurring_spend', label: Text('Spend more'), icon: Icon(Icons.trending_up_rounded)),
                ButtonSegment(value: 'increase_savings', label: Text('Save more'), icon: Icon(Icons.savings_outlined)),
              ],
              selected: {_type},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _type = s.first),
              style: ButtonStyle(
                textStyle: WidgetStatePropertyAll(AppText.caption.copyWith(fontWeight: FontWeight.w600)),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          Spacing.vMd,
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            style: AppText.body,
            decoration: _dec(
              _type == 'one_time_purchase' ? 'Price (₹)' : 'Amount per month (₹)',
              _type == 'one_time_purchase' ? '50000' : '5000',
            ),
          ),
          if (_type == 'one_time_purchase') ...[
            Spacing.vSm,
            TextField(
              controller: _label,
              maxLength: 40,
              style: AppText.body,
              decoration: _dec('What is it? (optional)', 'Phone, laptop…'),
            ),
            Spacing.vXs,
            InkWell(
              onTap: _pickDate,
              borderRadius: Radii.mdAll,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                child: Row(
                  children: [
                    const Icon(Icons.event_outlined, size: 18, color: AppColors.textSecondary),
                    Spacing.hSm,
                    Expanded(
                      child: Text(
                        _date == null ? 'Buying today' : 'Buying on ${formatShortDate(_date)}',
                        style: AppText.caption.copyWith(color: AppColors.textPrimary),
                      ),
                    ),
                    Text('Change', style: AppText.caption.copyWith(color: AppColors.primaryLight)),
                  ],
                ),
              ),
            ),
          ],
          if (_type == 'increase_savings' && goals.isNotEmpty) ...[
            Spacing.vSm,
            DropdownButtonFormField<String?>(
              initialValue: _goalId,
              isExpanded: true,
              dropdownColor: AppColors.elevated,
              style: AppText.body,
              decoration: _dec('Put it towards (optional)', null),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('Highest-priority goal')),
                for (final g in goals)
                  DropdownMenuItem<String?>(value: g.id, child: Text('${g.icon}  ${g.name}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _goalId = v),
            ),
          ],
          Spacing.vMd,
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _simulate,
              icon: const Icon(Icons.science_outlined, size: 18),
              label: const Text('Run simulation'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.textOnPrimary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: Radii.mdAll),
              ),
            ),
          ),
          Spacing.vXs,
          Text('Simulations never change your transactions, budgets or goals.',
              style: AppText.caption.copyWith(fontSize: 11)),
        ],
      ),
    );
  }

  InputDecoration _dec(String label, String? hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: AppText.caption,
        hintStyle: AppText.caption.copyWith(color: AppColors.textHint),
        filled: true,
        fillColor: AppColors.elevated,
        counterText: '',
        border: OutlineInputBorder(borderRadius: Radii.mdAll, borderSide: BorderSide.none),
      );
}

// ---------------------------------------------------------------------------
// Result
// ---------------------------------------------------------------------------

Color _verdictColor(String v) => switch (v) {
      'comfortable' => AppColors.primary,
      'tight' => AppColors.warning,
      'not_recommended' => AppColors.error,
      _ => AppColors.textSecondary,
    };

String _verdictLabel(String v) => switch (v) {
      'comfortable' => 'Looks affordable',
      'tight' => 'Tight',
      'not_recommended' => 'Not recommended',
      _ => 'Not enough data',
    };

IconData _verdictIcon(String v) => switch (v) {
      'comfortable' => Icons.check_circle_outline_rounded,
      'tight' => Icons.error_outline_rounded,
      'not_recommended' => Icons.cancel_outlined,
      _ => Icons.help_outline_rounded,
    };

class _ResultView extends StatelessWidget {
  final SimulationResult result;
  final String? asked;

  const _ResultView({required this.result, this.asked});

  @override
  Widget build(BuildContext context) {
    final r = result;
    final color = _verdictColor(r.verdict);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Hypothetical banner: this is never real data.
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          decoration: BoxDecoration(
            color: AppColors.gold.withOpacity(0.12),
            borderRadius: Radii.mdAll,
            border: Border.all(color: AppColors.gold.withOpacity(0.4)),
          ),
          child: Row(
            children: [
              const Icon(Icons.science_outlined, color: AppColors.gold, size: 18),
              Spacing.hSm,
              Expanded(
                child: Text('Hypothetical result — nothing in your account was changed.',
                    style: AppText.caption.copyWith(color: AppColors.goldLight)),
              ),
            ],
          ),
        ),
        Spacing.vMd,
        IntelCard(
          color: color,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (asked != null) ...[
                Text('"$asked"', style: AppText.caption.copyWith(fontStyle: FontStyle.italic)),
                Spacing.vSm,
              ],
              Row(
                children: [
                  Icon(_verdictIcon(r.verdict), color: color, size: 22),
                  Spacing.hSm,
                  Expanded(child: Text(_verdictLabel(r.verdict), style: AppText.h2.copyWith(color: color, fontSize: 20))),
                  const ProvenanceChip(Provenance.hypothetical),
                ],
              ),
              Spacing.vSm,
              Text(r.headline, style: AppText.body),
              if (r.reasons.isNotEmpty) ...[
                Spacing.vMd,
                for (final reason in r.reasons)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                          ),
                        ),
                        Spacing.hSm,
                        Expanded(child: Text(reason, style: AppText.caption.copyWith(color: AppColors.textPrimary))),
                      ],
                    ),
                  ),
              ],
              Spacing.vSm,
              Row(
                children: [
                  ConfidenceBadge(r.confidence),
                  const Spacer(),
                  Text(r.understoodBy == 'ai' ? 'Question read by AI · maths by rules' : 'Calculated by rules',
                      style: AppText.caption.copyWith(fontSize: 10.5)),
                ],
              ),
            ],
          ),
        ),
        if (r.baseline != null && r.simulated != null) ...[
          Spacing.vLg,
          _CashCompare(baseline: r.baseline!, simulated: r.simulated!),
        ],
        if (r.series.length >= 2) ...[
          Spacing.vLg,
          IntelCard(
            color: AppColors.info,
            padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.lg, Spacing.lg, Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: Spacing.sm),
                  child: Row(
                    children: [
                      const _Legend(color: AppColors.textSecondary, label: 'As things are', dashed: true),
                      Spacing.hLg,
                      const _Legend(color: AppColors.gold, label: 'With this change'),
                    ],
                  ),
                ),
                Spacing.vMd,
                SizedBox(
                  height: 170,
                  child: _CompareChart(series: r.series, balanceMode: r.simulated?.mode == 'balance'),
                ),
              ],
            ),
          ),
        ],
        if (r.billsAtRisk.isNotEmpty) ...[
          Spacing.vLg,
          const SectionTitle('Bills that could be at risk'),
          IntelCard(
            color: AppColors.error,
            padding: const EdgeInsets.all(Spacing.md),
            child: Column(
              children: [
                for (final b in r.billsAtRisk)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.receipt_long_outlined, color: AppColors.error, size: 18),
                        Spacing.hSm,
                        Expanded(child: Text('${b['name'] ?? 'Bill'}', style: AppText.body)),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(formatInr((b['amount'] as num?)?.toDouble()), style: AppText.body),
                            Text('due ${formatShortDate(DateTime.tryParse('${b['date']}'))}', style: AppText.caption),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (r.goalsImpact.isNotEmpty) ...[
          Spacing.vLg,
          const SectionTitle('Effect on your goals'),
          for (final g in r.goalsImpact) ...[
            _GoalImpactTile(impact: g),
            Spacing.vSm,
          ],
        ],
        Spacing.vSm,
        AssumptionsList(r.assumptions),
        if (r.disclaimer.isNotEmpty)
          Text(r.disclaimer, style: AppText.caption.copyWith(fontSize: 11, color: AppColors.textHint)),
      ],
    );
  }
}

class _CashCompare extends StatelessWidget {
  final SimulationCashSummary baseline;
  final SimulationCashSummary simulated;

  const _CashCompare({required this.baseline, required this.simulated});

  @override
  Widget build(BuildContext context) {
    final balanceMode = simulated.mode == 'balance';
    final rows = <(String, double?, double?)>[
      if (balanceMode && (baseline.beforePayday != null || simulated.beforePayday != null))
        ('Left before payday', baseline.beforePayday, simulated.beforePayday),
      if (balanceMode) ('Lowest balance', baseline.lowestBalance, simulated.lowestBalance),
      (balanceMode ? 'Balance at end of period' : 'Net change over period', baseline.endBalance, simulated.endBalance),
    ];
    return IntelCard(
      color: AppColors.info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Cash flow', style: AppText.title)),
              const ProvenanceChip(Provenance.forecast),
            ],
          ),
          if (!balanceMode) ...[
            Spacing.vXs,
            Text('Add your current balance for a fuller answer. This shows only the change.',
                style: AppText.caption),
          ],
          Spacing.vMd,
          Row(
            children: [
              const Expanded(flex: 5, child: SizedBox()),
              Expanded(flex: 4, child: Text('Now', textAlign: TextAlign.end, style: AppText.caption)),
              Expanded(flex: 4, child: Text('What if', textAlign: TextAlign.end, style: AppText.caption.copyWith(color: AppColors.gold))),
            ],
          ),
          const Divider(color: AppColors.divider, height: Spacing.lg),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(flex: 5, child: Text(row.$1, style: AppText.caption.copyWith(color: AppColors.textPrimary))),
                  Expanded(flex: 4, child: Text(formatInr(row.$2), textAlign: TextAlign.end, style: AppText.body)),
                  Expanded(
                    flex: 4,
                    child: Text(
                      formatInr(row.$3),
                      textAlign: TextAlign.end,
                      style: AppText.body.copyWith(
                        fontWeight: FontWeight.w600,
                        color: (row.$3 ?? 0) < 0 && balanceMode ? AppColors.error : AppColors.goldLight,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (simulated.shortageDate != null && baseline.shortageDate != simulated.shortageDate) ...[
            Spacing.vSm,
            Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: AppColors.error, size: 16),
                Spacing.hXs,
                Expanded(
                  child: Text('Balance could fall below zero around ${formatShortDate(simulated.shortageDate)}.',
                      style: AppText.caption.copyWith(color: AppColors.error)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _GoalImpactTile extends StatelessWidget {
  final SimulationGoalImpact impact;

  const _GoalImpactTile({required this.impact});

  @override
  Widget build(BuildContext context) {
    final change = impact.monthsChange;
    final (Color color, String text) = switch (change) {
      null => (AppColors.textSecondary, impact.note ?? 'No timing estimate'),
      0 => (AppColors.textSecondary, 'No change in timing'),
      > 0 => (AppColors.error, '$change month${change == 1 ? '' : 's'} later'),
      _ => (AppColors.primary, '${-change} month${change == -1 ? '' : 's'} sooner'),
    };
    return IntelCard(
      color: color,
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(impact.name, style: AppText.body.copyWith(fontWeight: FontWeight.w600))),
              Text(text, style: AppText.caption.copyWith(color: color, fontWeight: FontWeight.w600)),
            ],
          ),
          if (impact.monthlyBefore != null || impact.monthlyAfter != null) ...[
            Spacing.vXs,
            Text(
              'Monthly toward it: ${formatInr(impact.monthlyBefore)} → ${formatInr(impact.monthlyAfter)}',
              style: AppText.caption,
            ),
          ],
          if (impact.completionBefore != null || impact.completionAfter != null) ...[
            Spacing.vXs,
            Text(
              'Estimated finish: ${formatMonthYear(impact.completionBefore)} → ${formatMonthYear(impact.completionAfter)}',
              style: AppText.caption,
            ),
          ],
          if (impact.note != null && change != null) ...[
            Spacing.vXs,
            Text(impact.note!, style: AppText.caption.copyWith(fontSize: 11)),
          ],
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;
  final bool dashed;

  const _Legend({required this.color, required this.label, this.dashed = false});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 3,
          decoration: BoxDecoration(
            color: dashed ? null : color,
            border: dashed ? Border(bottom: BorderSide(color: color, width: 2)) : null,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Spacing.hXs,
        Text(label, style: AppText.caption.copyWith(fontSize: 11)),
      ],
    );
  }
}

class _CompareChart extends StatelessWidget {
  final List<SimulationSeriesPoint> series;
  final bool balanceMode;

  const _CompareChart({required this.series, required this.balanceMode});

  @override
  Widget build(BuildContext context) {
    final base = <FlSpot>[];
    final sim = <FlSpot>[];
    for (var i = 0; i < series.length; i++) {
      base.add(FlSpot(i.toDouble(), series[i].baseline));
      sim.add(FlSpot(i.toDouble(), series[i].simulated));
    }
    final values = [...series.map((p) => p.baseline), ...series.map((p) => p.simulated), 0.0];
    var minY = values.reduce(math.min);
    var maxY = values.reduce(math.max);
    final pad = math.max((maxY - minY) * 0.1, 500.0);
    minY -= pad;
    maxY += pad;
    final step = math.max(1, (series.length / 4).floor());

    return LineChart(
      LineChartData(
        minY: minY,
        maxY: maxY,
        minX: 0,
        maxX: (series.length - 1).toDouble(),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.divider, strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 48,
              getTitlesWidget: (v, meta) {
                if (v == meta.min || v == meta.max) return const SizedBox.shrink();
                return Text(_compact(v), style: AppText.caption.copyWith(fontSize: 10));
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              interval: step.toDouble(),
              getTitlesWidget: (v, meta) {
                final i = v.round();
                if (i < 0 || i >= series.length || v != i.toDouble()) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(formatShortDate(series[i].date), style: AppText.caption.copyWith(fontSize: 10)),
                );
              },
            ),
          ),
        ),
        extraLinesData: ExtraLinesData(horizontalLines: [
          if (balanceMode) HorizontalLine(y: 0, color: AppColors.error.withOpacity(0.6), strokeWidth: 1),
        ]),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => AppColors.elevated,
            getTooltipItems: (spots) => spots.map((s) {
              final p = series[s.x.round()];
              final label = s.barIndex == 0 ? 'Now' : 'What if';
              return LineTooltipItem(
                '${s.barIndex == 0 ? '${formatShortDate(p.date)}\n' : ''}$label: ${formatInr(s.y)}',
                AppText.caption.copyWith(color: s.barIndex == 0 ? AppColors.textPrimary : AppColors.goldLight),
              );
            }).toList(),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: base,
            color: AppColors.textSecondary,
            barWidth: 1.5,
            dashArray: [5, 4],
            dotData: const FlDotData(show: false),
          ),
          LineChartBarData(
            spots: sim,
            color: AppColors.gold,
            barWidth: 2.5,
            dotData: const FlDotData(show: false),
          ),
        ],
      ),
    );
  }

  static String _compact(double v) {
    final a = v.abs();
    final sign = v < 0 ? '-' : '';
    if (a >= 100000) return '$sign₹${(a / 100000).toStringAsFixed(1)}L';
    if (a >= 1000) return '$sign₹${(a / 1000).toStringAsFixed(0)}k';
    return '$sign₹${a.toStringAsFixed(0)}';
  }
}
