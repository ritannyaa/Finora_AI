import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../constants/app_motion.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_text.dart';
import '../../models/agent_models.dart';
import '../../models/cash_flow_forecast_model.dart';
import '../../models/financial_goal_model.dart';
import '../../providers/goals_provider.dart';
import '../../providers/intelligence_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/intelligence_widgets.dart';
import 'alerts_screen.dart';
import 'cash_flow_forecast_screen.dart';
import 'goal_detail_screen.dart';
import 'goals_planner_screen.dart';
import 'what_if_screen.dart';

/// One place for Finora's intelligence: proactive insights, the cash-flow
/// outlook, goals, unusual-spending alerts and the what-if simulator.
class IntelligenceHubScreen extends StatefulWidget {
  const IntelligenceHubScreen({super.key});

  @override
  State<IntelligenceHubScreen> createState() => _IntelligenceHubScreenState();
}

class _IntelligenceHubScreenState extends State<IntelligenceHubScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    await Future.wait([
      context.read<IntelligenceProvider>().fetchAll(),
      context.read<GoalsProvider>().fetchGoals(),
    ]);
  }

  void _open(Widget screen) => Navigator.of(context).push(AppRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final intel = context.watch<IntelligenceProvider>();
    final goals = context.watch<GoalsProvider>();
    final firstLoad = intel.isLoading && !intel.hasLoaded && intel.forecast == null;

    return IntelScaffold(
      header: IntelHeader(
        title: 'Intelligence',
        subtitle: 'Forecasts, goals and alerts',
        actions: [
          CountBadge(
            count: intel.unreadCount,
            child: IconButton(
              tooltip: 'Alerts',
              icon: const Icon(Icons.notifications_none_rounded, color: AppColors.textPrimary),
              onPressed: () => _open(const AlertsScreen()),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        color: AppColors.primary,
        backgroundColor: AppColors.surface,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xxxl),
          children: [
            if (firstLoad)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: Spacing.xxl),
                child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
              )
            else ...[
              // ---------------- Insights ----------------
              _InsightsSection(
                insights: intel.insights,
                error: intel.insightsError,
                onOpen: _openInsight,
                onDismiss: _dismissInsight,
              ),
              Spacing.vLg,

              // ---------------- Cash-flow outlook ----------------
              SectionTitle('Cash-flow outlook',
                  trailing: _SeeAll(onTap: () => _open(const CashFlowForecastScreen()))),
              _ForecastSummary(
                forecast: intel.forecast,
                error: intel.forecastError,
                onTap: () => _open(const CashFlowForecastScreen()),
                onRetry: () => intel.refreshForecast(),
              ),
              Spacing.vLg,

              // ---------------- What-if ----------------
              _WhatIfEntry(onTap: () => _open(const WhatIfScreen())),
              Spacing.vLg,

              // ---------------- Goals ----------------
              SectionTitle('Goals', trailing: _SeeAll(onTap: () => _open(const GoalsPlannerScreen()))),
              _GoalsStrip(
                goals: goals.activeGoals,
                error: goals.error,
                loading: goals.isLoading && goals.goals.isEmpty,
                onOpen: (g) => _open(GoalDetailScreen(goalId: g.id)),
                onCreate: () => showGoalFormSheet(context),
                onRetry: () => goals.fetchGoals(),
              ),
              Spacing.vLg,

              // ---------------- Alerts ----------------
              SectionTitle('Unusual activity', trailing: _SeeAll(onTap: () => _open(const AlertsScreen()))),
              _AlertsPreview(intel: intel),
            ],
          ],
        ),
      ),
    );
  }

  void _openInsight(AgentInsight i) {
    if (i.goalId != null) {
      _open(GoalDetailScreen(goalId: i.goalId!));
    } else if (i.kind == 'cash_flow' || i.type == 'upcoming_payments') {
      _open(const CashFlowForecastScreen());
    } else if (i.type == 'anomalies_pending') {
      _open(const AlertsScreen());
    }
  }

  Future<void> _dismissInsight(AgentInsight i) async {
    try {
      await context.read<IntelligenceProvider>().dismissInsight(i);
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    }
  }
}

class _SeeAll extends StatelessWidget {
  final VoidCallback onTap;

  const _SeeAll({required this.onTap});

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: AppColors.primaryLight,
          visualDensity: VisualDensity.compact,
        ),
        child: const Text('See all'),
      );
}

// ---------------------------------------------------------------------------
// Insights
// ---------------------------------------------------------------------------

class _InsightsSection extends StatelessWidget {
  final List<AgentInsight> insights;
  final String? error;
  final ValueChanged<AgentInsight> onOpen;
  final ValueChanged<AgentInsight> onDismiss;

  const _InsightsSection({required this.insights, this.error, required this.onOpen, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('For you'),
        if (error != null && insights.isEmpty)
          InlineNotice(message: error!, icon: Icons.cloud_off_rounded, color: AppColors.warning)
        else if (insights.isEmpty)
          const InlineNotice(
            message: 'Nothing needs your attention right now. Insights appear here as Finora learns your patterns.',
            icon: Icons.check_circle_outline_rounded,
            color: AppColors.primary,
          )
        else
          for (final i in insights) ...[
            _InsightCard(insight: i, onTap: () => onOpen(i), onDismiss: () => onDismiss(i)),
            Spacing.vSm,
          ],
      ],
    );
  }
}

class _InsightCard extends StatelessWidget {
  final AgentInsight insight;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  const _InsightCard({required this.insight, required this.onTap, required this.onDismiss});

  IconData get _icon => switch (insight.type) {
        'spending_up' => Icons.trending_up_rounded,
        'spending_down' => Icons.trending_down_rounded,
        'upcoming_payments' => Icons.event_note_outlined,
        'goal_behind' || 'goal_sooner' => Icons.flag_outlined,
        'anomalies_pending' => Icons.manage_search_rounded,
        _ => Icons.account_balance_wallet_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final color = insight.severity == 'low' ? AppColors.primary : severityColor(insight.severity);
    final isForecast = insight.kind == 'cash_flow';
    return PressableScale(
      onTap: onTap,
      child: IntelCard(
        color: color,
        padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.md, Spacing.xs, Spacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: color.withOpacity(0.18), shape: BoxShape.circle),
              child: Icon(_icon, size: 18, color: color),
            ),
            Spacing.hMd,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(insight.title, style: AppText.title.copyWith(fontSize: 15)),
                  Spacing.vXs,
                  Text(insight.text, style: AppText.caption.copyWith(color: AppColors.textPrimary)),
                  Spacing.vSm,
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (isForecast) const ProvenanceChip(Provenance.forecast),
                      if (insight.isAiWorded) const ProvenanceChip(Provenance.ai),
                      if (!isForecast && !insight.isAiWorded)
                        const ProvenanceChip(Provenance.actual, label: 'From your data'),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Dismiss',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textSecondary),
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Forecast summary
// ---------------------------------------------------------------------------

Color forecastStatusColor(String status) => switch (status) {
      'shortage' => AppColors.error,
      'below_buffer' || 'at_risk' => AppColors.warning,
      'ok' => AppColors.primary,
      _ => AppColors.info,
    };

class _ForecastSummary extends StatelessWidget {
  final CashFlowForecast? forecast;
  final String? error;
  final VoidCallback onTap;
  final VoidCallback onRetry;

  const _ForecastSummary({this.forecast, this.error, required this.onTap, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final f = forecast;
    if (f == null) {
      return InlineNotice(
        message: error ?? 'The cash-flow outlook is not available yet.',
        icon: Icons.timeline_rounded,
        color: error != null ? AppColors.warning : AppColors.info,
        onRetry: onRetry,
      );
    }
    final color = forecastStatusColor(f.status);
    final figures = <(String, String)>[
      if (f.hasBalance && f.beforePayday != null)
        ('Left before payday${f.beforePaydayDate != null ? ' (${formatShortDate(f.beforePaydayDate)})' : ''}',
            formatInr(f.beforePayday)),
      if (f.hasBalance && f.lowestBalance != null)
        ('Lowest point${f.lowestDate != null ? ' (${formatShortDate(f.lowestDate)})' : ''}', formatInr(f.lowestBalance)),
      if (!f.hasBalance) ('Expected net change', formatInr(f.endExpected)),
    ];
    return PressableScale(
      onTap: onTap,
      child: IntelCard(
        color: color,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(f.isWarning ? Icons.warning_amber_rounded : Icons.timeline_rounded, color: color, size: 20),
                Spacing.hSm,
                const Expanded(child: SizedBox()),
                const ProvenanceChip(Provenance.forecast),
              ],
            ),
            Spacing.vSm,
            Text(f.message, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
            if (figures.isNotEmpty) ...[
              Spacing.vMd,
              for (final fig in figures)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(fig.$1, style: AppText.caption)),
                      Text(fig.$2, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
            ],
            Spacing.vSm,
            Row(
              children: [
                ConfidenceBadge(f.confidence),
                const Spacer(),
                Text('View forecast', style: AppText.caption.copyWith(color: AppColors.primaryLight)),
                const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.primaryLight),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// What-if entry
// ---------------------------------------------------------------------------

class _WhatIfEntry extends StatelessWidget {
  final VoidCallback onTap;

  const _WhatIfEntry({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      child: IntelCard(
        color: AppColors.gold,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: AppColors.gold.withOpacity(0.2), shape: BoxShape.circle),
              child: const Icon(Icons.science_outlined, color: AppColors.gold, size: 20),
            ),
            Spacing.hMd,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What if…?', style: AppText.title),
                  const SizedBox(height: 2),
                  Text('"Can I afford a ₹50,000 phone?" Test it without touching your money.',
                      style: AppText.caption),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Goals strip
// ---------------------------------------------------------------------------

class _GoalsStrip extends StatelessWidget {
  final List<FinancialGoal> goals;
  final String? error;
  final bool loading;
  final ValueChanged<FinancialGoal> onOpen;
  final VoidCallback onCreate;
  final VoidCallback onRetry;

  const _GoalsStrip({
    required this.goals,
    this.error,
    required this.loading,
    required this.onOpen,
    required this.onCreate,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }
    if (error != null && goals.isEmpty) {
      return InlineNotice(message: error!, icon: Icons.cloud_off_rounded, color: AppColors.warning, onRetry: onRetry);
    }
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: goals.length + 1,
        separatorBuilder: (_, __) => Spacing.hMd,
        itemBuilder: (context, i) {
          if (i == goals.length) return _NewGoalTile(onTap: onCreate, first: goals.isEmpty);
          return _GoalMini(goal: goals[i], onTap: () => onOpen(goals[i]));
        },
      ),
    );
  }
}

class _GoalMini extends StatelessWidget {
  final FinancialGoal goal;
  final VoidCallback onTap;

  const _GoalMini({required this.goal, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = goal.progress;
    final color = goal.status == 'paused' ? AppColors.textSecondary : goalStatusColor(p.status);
    return SizedBox(
      width: 170,
      child: PressableScale(
        onTap: onTap,
        child: IntelCard(
          color: color,
          padding: const EdgeInsets.all(Spacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(goal.icon, style: const TextStyle(fontSize: 18)),
                  Spacing.hSm,
                  Expanded(
                    child: Text(goal.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
              const Spacer(),
              Text('${formatInr(p.saved)} of ${formatInr(p.target)}', style: AppText.caption.copyWith(fontSize: 11)),
              Spacing.vXs,
              ClipRRect(
                borderRadius: Radii.pillAll,
                child: LinearProgressIndicator(
                  value: (p.percent / 100).clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: AppColors.border,
                  valueColor: AlwaysStoppedAnimation(color),
                ),
              ),
              Spacing.vXs,
              Text(goal.status == 'paused' ? 'Paused' : goalStatusLabel(p.status),
                  style: AppText.caption.copyWith(color: color, fontSize: 11, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewGoalTile extends StatelessWidget {
  final VoidCallback onTap;
  final bool first;

  const _NewGoalTile({required this.onTap, required this.first});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: first ? 240 : 130,
      child: PressableScale(
        onTap: onTap,
        child: IntelCard(
          color: AppColors.primary,
          padding: const EdgeInsets.all(Spacing.md),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.add_circle_outline_rounded, color: AppColors.primaryLight, size: 28),
              Spacing.vSm,
              Text(first ? 'Set your first goal' : 'New goal',
                  textAlign: TextAlign.center, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
              if (first) ...[
                Spacing.vXs,
                Text('Finora works out how much to save each month.',
                    textAlign: TextAlign.center, style: AppText.caption.copyWith(fontSize: 11)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Alerts preview
// ---------------------------------------------------------------------------

class _AlertsPreview extends StatelessWidget {
  final IntelligenceProvider intel;

  const _AlertsPreview({required this.intel});

  Future<void> _act(BuildContext context, Future<void> Function() call) async {
    try {
      await call();
    } on ApiException catch (e) {
      if (context.mounted) AppSnackBar.error(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final anomalies = intel.alerts.where((a) => a.kind == 'anomaly').toList()
      ..sort((a, b) {
        if (a.isNew != b.isNew) return a.isNew ? -1 : 1;
        return (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0));
      });
    if (intel.alertsError != null && anomalies.isEmpty) {
      return InlineNotice(
        message: intel.alertsError!,
        icon: Icons.cloud_off_rounded,
        color: AppColors.warning,
        onRetry: () => intel.refreshAlerts(),
      );
    }
    if (anomalies.isEmpty) {
      return const InlineNotice(
        message: 'No unusual spending spotted. Finora compares new payments with your own history.',
        icon: Icons.verified_user_outlined,
        color: AppColors.primary,
      );
    }
    return Column(
      children: [
        for (final a in anomalies.take(3)) ...[
          AlertCard(
            alert: a,
            onSeen: a.isNew ? () => _act(context, () => intel.updateAlert(a, 'seen')) : null,
            onDismiss: () => _act(context, () => intel.updateAlert(a, 'dismiss')),
            onExpected: a.canMarkExpected ? () => _act(context, () => intel.updateAlert(a, 'expected')) : null,
          ),
          Spacing.vSm,
        ],
      ],
    );
  }
}
