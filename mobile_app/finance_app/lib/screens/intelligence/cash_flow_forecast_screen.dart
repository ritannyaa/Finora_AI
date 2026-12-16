import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../constants/app_motion.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_text.dart';
import '../../models/cash_flow_forecast_model.dart';
import '../../providers/intelligence_provider.dart';
import '../../widgets/intelligence_widgets.dart';
import '../budget_setup_screen.dart';

/// Day-by-day balance forecast up to payday, with shortage warnings.
class CashFlowForecastScreen extends StatefulWidget {
  const CashFlowForecastScreen({super.key});

  @override
  State<CashFlowForecastScreen> createState() => _CashFlowForecastScreenState();
}

class _CashFlowForecastScreenState extends State<CashFlowForecastScreen> {
  int? _horizon; // null = up to payday
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.read<IntelligenceProvider>().forecast == null) _load();
    });
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await context.read<IntelligenceProvider>().refreshForecast(horizonDays: _horizon);
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<IntelligenceProvider>();
    final f = p.forecast;
    return IntelScaffold(
      header: const IntelHeader(title: 'Cash flow forecast', subtitle: 'Will your money last until payday?'),
      body: RefreshIndicator(
        onRefresh: _load,
        color: AppColors.primary,
        backgroundColor: AppColors.surface,
        child: ListView(
          padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xxl + MediaQuery.of(context).padding.bottom),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            _HorizonPicker(
              value: _horizon,
              onChanged: (v) {
                setState(() => _horizon = v);
                _load();
              },
            ),
            Spacing.vMd,
            if (_loading && f == null)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
              )
            else if (f == null)
              InlineNotice(
                message: p.forecastError ?? 'No forecast yet.',
                icon: Icons.cloud_off_rounded,
                color: AppColors.error,
                onRetry: _load,
              )
            else ...[
              AnimatedOpacity(
                opacity: _loading ? 0.5 : 1,
                duration: AppMotion.fast,
                child: _ForecastBody(forecast: f),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HorizonPicker extends StatelessWidget {
  final int? value;
  final ValueChanged<int?> onChanged;

  const _HorizonPicker({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    const options = <(int?, String)>[(null, 'To payday'), (30, '30 days'), (60, '60 days'), (90, '90 days')];
    return Wrap(
      spacing: Spacing.sm,
      children: [
        for (final o in options)
          ChoiceChip(
            label: Text(o.$2),
            selected: value == o.$1,
            onSelected: (_) => onChanged(o.$1),
            selectedColor: AppColors.primary.withOpacity(0.25),
            backgroundColor: AppColors.surface,
            labelStyle: AppText.caption.copyWith(
                color: value == o.$1 ? AppColors.primaryLight : AppColors.textSecondary,
                fontWeight: FontWeight.w600),
            side: BorderSide(color: value == o.$1 ? AppColors.primary : AppColors.border),
            showCheckmark: false,
          ),
      ],
    );
  }
}

class _ForecastBody extends StatelessWidget {
  final CashFlowForecast forecast;

  const _ForecastBody({required this.forecast});

  Color get _accent => switch (forecast.status) {
        'shortage' => AppColors.error,
        'below_buffer' || 'at_risk' => AppColors.warning,
        'unknown_balance' => AppColors.info,
        _ => AppColors.primary,
      };

  @override
  Widget build(BuildContext context) {
    final f = forecast;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ---- headline status ----
        IntelCard(
          color: _accent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    f.status == 'shortage'
                        ? Icons.warning_amber_rounded
                        : f.status == 'unknown_balance'
                            ? Icons.help_outline_rounded
                            : f.isWarning || f.status == 'at_risk'
                                ? Icons.trending_down_rounded
                                : Icons.check_circle_outline_rounded,
                    color: _accent,
                  ),
                  Spacing.hSm,
                  const ProvenanceChip(Provenance.forecast),
                  const Spacer(),
                  ConfidenceBadge(f.confidence),
                ],
              ),
              Spacing.vMd,
              Text(f.message, style: AppText.title),
              if (f.insufficientHistory) ...[
                Spacing.vSm,
                Text('Only ${f.historyDays} day(s) of transactions so far — everyday spending isn\'t estimated yet.',
                    style: AppText.caption),
              ],
              if (!f.hasBalance) ...[
                Spacing.vMd,
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    AppRoute(builder: (_) => const BudgetSetupScreen(focusCashFlow: true)),
                  ),
                  icon: const Icon(Icons.account_balance_wallet_outlined, size: 16),
                  label: const Text('Add current balance'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.info,
                    side: const BorderSide(color: AppColors.info),
                  ),
                ),
              ],
            ],
          ),
        ),
        Spacing.vMd,

        // ---- key figures ----
        Row(
          children: [
            Expanded(
              child: _Figure(
                label: f.hasBalance ? 'Balance now' : 'Starting point',
                value: f.hasBalance ? formatInr(f.startingBalance) : 'Unknown',
                note: f.hasBalance
                    ? 'as of ${formatShortDate(f.balanceAsOf)}${f.balanceStale ? ' (old)' : ''}'
                    : 'add it in Budget',
                provenance: f.hasBalance ? Provenance.actual : null,
              ),
            ),
            Spacing.hMd,
            Expanded(
              child: _Figure(
                label: f.beforePaydayDate != null
                    ? (f.hasBalance ? 'Left before payday' : 'Net change to payday')
                    : (f.hasBalance ? 'At end of period' : 'Net change'),
                value: formatInr(f.beforePayday ?? f.endExpected),
                note: f.beforePaydayDate != null
                    ? 'on ${formatShortDate(f.beforePaydayDate)}'
                    : 'on ${formatShortDate(f.points.isNotEmpty ? f.points.last.date : null)}',
                provenance: Provenance.forecast,
                valueColor: (f.beforePayday ?? f.endExpected) < 0 ? AppColors.error : null,
              ),
            ),
          ],
        ),
        if (f.hasBalance) ...[
          Spacing.vMd,
          Row(
            children: [
              Expanded(
                child: _Figure(
                  label: 'Lowest point',
                  value: formatInr(f.lowestBalance),
                  note: 'around ${formatShortDate(f.lowestDate)}',
                  provenance: Provenance.forecast,
                  valueColor: (f.lowestBalance ?? 0) < 0 ? AppColors.error : null,
                ),
              ),
              Spacing.hMd,
              Expanded(
                child: _Figure(
                  label: 'May run short',
                  value: f.shortageDate != null ? formatShortDate(f.shortageDate) : 'Not expected',
                  note: f.shortageDate != null
                      ? 'at your usual pace'
                      : f.possibleShortageDate != null
                          ? 'possible ~${formatShortDate(f.possibleShortageDate)} if spending runs high'
                          : 'within this period',
                  provenance: Provenance.forecast,
                  valueColor: f.shortageDate != null ? AppColors.error : AppColors.primaryLight,
                ),
              ),
            ],
          ),
        ],
        Spacing.vLg,

        // ---- chart ----
        if (f.points.length > 1)
          IntelCard(
            color: AppColors.info,
            padding: const EdgeInsets.fromLTRB(Spacing.sm, Spacing.lg, Spacing.lg, Spacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: Spacing.sm),
                  child: Text(f.hasBalance ? 'Projected balance' : 'Projected net change', style: AppText.title),
                ),
                Spacing.vMd,
                SizedBox(height: 200, child: _ForecastChart(forecast: f)),
                Padding(
                  padding: const EdgeInsets.only(left: Spacing.sm, top: Spacing.sm),
                  child: Wrap(
                    spacing: Spacing.md,
                    runSpacing: 4,
                    children: [
                      const _Legend(color: AppColors.primaryLight, label: 'Expected'),
                      _Legend(color: AppColors.info.withOpacity(0.35), label: 'Range (light–heavy spending)'),
                      if (f.hasBalance && f.emergencyBuffer > 0)
                        const _Legend(color: AppColors.warning, label: 'Emergency buffer', dashed: true),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Spacing.vLg,

        // ---- what goes in and out ----
        const SectionTitle('Expected in this period'),
        IntelCard(
          color: AppColors.primary,
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
          child: Column(
            children: [
              _Line('Expected income', formatInr(f.totalIncome), color: AppColors.primaryLight),
              _Line('Committed bills', '− ${formatInr(f.totalBills)}'),
              _Line(
                'Everyday spending',
                f.insufficientHistory ? 'not estimated' : '− ${formatInr(f.totalEverydaySpending)}',
                note: f.insufficientHistory ? null : '≈ ${formatInr(f.dailySpending)}/day from your history',
              ),
            ],
          ),
        ),
        if (f.upcomingBills.isNotEmpty) ...[
          Spacing.vLg,
          SectionTitle('Upcoming bills (${f.upcomingBills.length})'),
          IntelCard(
            color: AppColors.bills,
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
            child: Column(
              children: [
                for (final b in f.upcomingBills)
                  _BillRow(
                    bill: b,
                    atRisk: f.billsAtRisk.any((r) => r.name == b.name && r.dueDate == b.dueDate),
                  ),
              ],
            ),
          ),
        ],
        Spacing.vMd,
        AssumptionsList(f.assumptions),
        Text(
          'Forecasts are estimates from your past transactions, not guarantees.',
          style: AppText.caption.copyWith(fontSize: 11, color: AppColors.textHint),
        ),
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  final String label;
  final String value;
  final String? note;
  final Provenance? provenance;
  final Color? valueColor;

  const _Figure({required this.label, required this.value, this.note, this.provenance, this.valueColor});

  @override
  Widget build(BuildContext context) {
    return IntelCard(
      color: AppColors.elevated,
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text(label, style: AppText.caption, overflow: TextOverflow.ellipsis)),
          ]),
          Spacing.vXs,
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: AppText.h2.copyWith(color: valueColor)),
          ),
          if (note != null) Text(note!, style: AppText.caption.copyWith(fontSize: 11), maxLines: 2),
          if (provenance != null) ...[Spacing.vSm, ProvenanceChip(provenance!)],
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final String label;
  final String value;
  final String? note;
  final Color? color;

  const _Line(this.label, this.value, {this.note, this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppText.body),
                if (note != null) Text(note!, style: AppText.caption.copyWith(fontSize: 11)),
              ],
            ),
          ),
          Text(value, style: AppText.body.copyWith(fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}

class _BillRow extends StatelessWidget {
  final UpcomingBill bill;
  final bool atRisk;

  const _BillRow({required this.bill, required this.atRisk});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(atRisk ? Icons.error_outline_rounded : Icons.event_outlined,
              size: 18, color: atRisk ? AppColors.error : AppColors.textSecondary),
          Spacing.hMd,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(bill.name, style: AppText.body),
                Text(
                  atRisk
                      ? 'May not be covered on ${formatShortDate(bill.dueDate)}'
                      : '${bill.status == 'due' ? 'Due since' : 'Due'} ${formatShortDate(bill.dueDate)}',
                  style: AppText.caption.copyWith(color: atRisk ? AppColors.error : null, fontSize: 11),
                ),
              ],
            ),
          ),
          Text(formatInr(bill.amount), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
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
          height: dashed ? 2 : 8,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 6),
        Text(label, style: AppText.caption.copyWith(fontSize: 11)),
      ],
    );
  }
}

class _ForecastChart extends StatelessWidget {
  final CashFlowForecast forecast;

  const _ForecastChart({required this.forecast});

  @override
  Widget build(BuildContext context) {
    final pts = forecast.points;
    final expected = <FlSpot>[];
    final low = <FlSpot>[];
    final high = <FlSpot>[];
    for (var i = 0; i < pts.length; i++) {
      expected.add(FlSpot(i.toDouble(), pts[i].expected));
      low.add(FlSpot(i.toDouble(), pts[i].low));
      high.add(FlSpot(i.toDouble(), pts[i].high));
    }
    final values = [...pts.map((p) => p.low), ...pts.map((p) => p.high), 0.0];
    if (forecast.hasBalance && forecast.emergencyBuffer > 0) values.add(forecast.emergencyBuffer);
    var minY = values.reduce(math.min);
    var maxY = values.reduce(math.max);
    final pad = math.max((maxY - minY) * 0.1, 500.0);
    minY -= pad;
    maxY += pad;
    final step = math.max(1, (pts.length / 4).floor());

    return LineChart(
      LineChartData(
        minY: minY,
        maxY: maxY,
        minX: 0,
        maxX: (pts.length - 1).toDouble(),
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
                if (i < 0 || i >= pts.length || v != i.toDouble()) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(i == 0 ? 'Today' : formatShortDate(pts[i].date),
                      style: AppText.caption.copyWith(fontSize: 10)),
                );
              },
            ),
          ),
        ),
        extraLinesData: ExtraLinesData(horizontalLines: [
          HorizontalLine(y: 0, color: AppColors.error.withOpacity(0.6), strokeWidth: 1),
          if (forecast.hasBalance && forecast.emergencyBuffer > 0)
            HorizontalLine(
              y: forecast.emergencyBuffer,
              color: AppColors.warning.withOpacity(0.8),
              strokeWidth: 1,
              dashArray: [6, 4],
            ),
        ]),
        betweenBarsData: [
          BetweenBarsData(fromIndex: 1, toIndex: 2, color: AppColors.info.withOpacity(0.18)),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => AppColors.elevated,
            getTooltipItems: (spots) => spots.map((s) {
              if (s.barIndex != 0) return null;
              final p = pts[s.x.round()];
              return LineTooltipItem(
                '${formatShortDate(p.date)}\n${formatInr(p.expected)}${p.isPredicted ? ' (forecast)' : ''}',
                AppText.caption.copyWith(color: AppColors.textPrimary),
              );
            }).toList(),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: expected,
            isCurved: false,
            color: AppColors.primaryLight,
            barWidth: 2.5,
            dotData: FlDotData(
              show: true,
              checkToShowDot: (spot, _) => spot.x == 0 || (forecast.shortageDate != null &&
                  pts[spot.x.round()].date == forecast.shortageDate),
              getDotPainter: (spot, _, __, ___) => FlDotCirclePainter(
                radius: 4,
                color: spot.x == 0 ? AppColors.primary : AppColors.error,
                strokeWidth: 2,
                strokeColor: AppColors.background,
              ),
            ),
          ),
          LineChartBarData(spots: low, color: Colors.transparent, barWidth: 0, dotData: const FlDotData(show: false)),
          LineChartBarData(spots: high, color: Colors.transparent, barWidth: 0, dotData: const FlDotData(show: false)),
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
