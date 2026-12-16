import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_text.dart';
import '../../models/financial_goal_model.dart';
import '../../providers/goals_provider.dart';
import '../../services/api_service.dart';
import '../../services/intelligence_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/glass_confirm_dialog.dart';
import '../../widgets/intelligence_widgets.dart';
import 'goals_planner_screen.dart';

/// One goal: progress, the monthly plan, suggestions, and contributions.
class GoalDetailScreen extends StatefulWidget {
  final String goalId;

  const GoalDetailScreen({super.key, required this.goalId});

  @override
  State<GoalDetailScreen> createState() => _GoalDetailScreenState();
}

class _GoalDetailScreenState extends State<GoalDetailScreen> {
  FinancialGoal? _goal;
  GoalPlan? _plan;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        IntelligenceService.getGoal(widget.goalId),
        IntelligenceService.getPlan(widget.goalId),
      ]);
      _goal = results[0] as FinancialGoal;
      _plan = results[1] as GoalPlan;
      _error = null;
    } on ApiException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Could not load this goal.';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _afterChange() async {
    await _load();
    if (mounted) context.read<GoalsProvider>().fetchGoals();
  }

  Future<void> _contribute({required bool withdraw}) async {
    final amount = await _askAmount(context, withdraw: withdraw, maxWithdraw: _goal!.progress.saved);
    if (amount == null || !mounted) return;
    // One id per confirmed dialog: a retry after a timeout cannot double-count.
    final requestId = IntelligenceService.newRequestId();
    try {
      await context.read<GoalsProvider>().addContribution(
            widget.goalId,
            withdraw ? -amount.$1 : amount.$1,
            note: amount.$2,
            requestId: requestId,
          );
      if (!mounted) return;
      AppSnackBar.success(context, withdraw ? 'Withdrawal recorded' : 'Added ${formatInr(amount.$1)}');
      await _afterChange();
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    }
  }

  Future<void> _apply(GoalSuggestion s) async {
    final ok = await showGlassConfirmDialog(
      context,
      title: 'Apply this change?',
      message: '${s.title}.\n\nYou can change it again any time.',
      confirmLabel: 'Apply',
      icon: Icons.lightbulb_outline_rounded,
      color: AppColors.gold,
    );
    if (!ok || !mounted) return;
    try {
      await context.read<GoalsProvider>().updateGoal(widget.goalId, s.apply);
      if (mounted) AppSnackBar.success(context, 'Goal updated');
      await _afterChange();
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    }
  }

  Future<void> _menu(String action) async {
    final provider = context.read<GoalsProvider>();
    try {
      switch (action) {
        case 'edit':
          await showGoalFormSheet(context, existing: _goal);
          await _load();
          break;
        case 'pause':
        case 'resume':
          await provider.updateGoal(widget.goalId, {'status': action == 'pause' ? 'paused' : 'active'});
          await _afterChange();
          break;
        case 'archive':
          final ok = await showGlassConfirmDialog(
            context,
            title: 'Archive this goal?',
            message: 'It disappears from your plan. Its history is kept.',
            confirmLabel: 'Archive',
            icon: Icons.archive_outlined,
          );
          if (!ok) return;
          await provider.archiveGoal(widget.goalId);
          if (mounted) Navigator.pop(context);
          break;
      }
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    }
  }

  Future<void> _deleteContribution(GoalContribution c) async {
    final ok = await showGlassConfirmDialog(
      context,
      title: 'Remove this entry?',
      message: '${c.isWithdrawal ? 'Withdrawal' : 'Contribution'} of ${formatInr(c.amount.abs())} '
          'on ${formatShortDate(c.date)} will be removed from this goal.',
      confirmLabel: 'Remove',
      icon: Icons.delete_outline_rounded,
    );
    if (!ok || !mounted) return;
    try {
      await IntelligenceService.deleteContribution(widget.goalId, c.id);
      await _afterChange();
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = _goal;
    return IntelScaffold(
      header: IntelHeader(
        title: g?.name ?? 'Goal',
        subtitle: g != null ? 'Target ${formatInr(g.targetAmount)} by ${formatMonthYear(g.targetDate)}' : null,
        actions: [
          if (g != null && g.status != 'archived')
            PopupMenuButton<String>(
              color: AppColors.elevated,
              onSelected: _menu,
              icon: const Icon(Icons.more_vert_rounded, color: AppColors.textPrimary),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit goal')),
                if (g.status == 'active') const PopupMenuItem(value: 'pause', child: Text('Pause')),
                if (g.status == 'paused') const PopupMenuItem(value: 'resume', child: Text('Resume')),
                const PopupMenuItem(value: 'archive', child: Text('Archive')),
              ],
            ),
        ],
      ),
      body: _loading && g == null
          ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
          : g == null
              ? Padding(
                  padding: const EdgeInsets.all(Spacing.lg),
                  child: InlineNotice(message: _error ?? 'Goal not found', color: AppColors.error, onRetry: _load),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  color: AppColors.primary,
                  backgroundColor: AppColors.surface,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                        Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xxl + MediaQuery.of(context).padding.bottom),
                    children: [
                      _Hero(goal: g),
                      Spacing.vMd,
                      if (g.status != 'achieved' && g.status != 'archived')
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => _contribute(withdraw: false),
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('Add money'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: AppColors.textOnPrimary,
                                ),
                              ),
                            ),
                            Spacing.hMd,
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: g.progress.saved > 0 ? () => _contribute(withdraw: true) : null,
                                icon: const Icon(Icons.remove_rounded),
                                label: const Text('Withdraw'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.textPrimary,
                                  side: const BorderSide(color: AppColors.border),
                                ),
                              ),
                            ),
                          ],
                        ),
                      Spacing.vLg,
                      _PlanStats(goal: g),
                      if (_plan != null && g.status != 'achieved') ...[
                        Spacing.vLg,
                        _PlanSection(plan: _plan!, onApply: _apply),
                      ],
                      Spacing.vLg,
                      SectionTitle('History (${g.contributions.length})'),
                      if (g.contributions.isEmpty)
                        const Text('Log money you set aside for this goal and Finora tracks your pace.',
                            style: AppText.caption)
                      else
                        IntelCard(
                          color: AppColors.elevated,
                          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xs),
                          child: Column(
                            children: [
                              for (final c in g.contributions)
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                    c.isWithdrawal ? Icons.south_west_rounded : Icons.north_east_rounded,
                                    color: c.isWithdrawal ? AppColors.warning : AppColors.primary,
                                    size: 18,
                                  ),
                                  title: Text(
                                    '${c.isWithdrawal ? '−' : '+'} ${formatInr(c.amount.abs(), decimals: c.amount % 1 == 0 ? 0 : 2)}',
                                    style: AppText.body.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  subtitle: Text(
                                    [formatShortDate(c.date), if (c.note != null) c.note!].join(' · '),
                                    style: AppText.caption,
                                  ),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textHint),
                                    onPressed: () => _deleteContribution(c),
                                    tooltip: 'Remove entry',
                                  ),
                                ),
                            ],
                          ),
                        ),
                      if (g.progress.fromRoundups > 0) ...[
                        Spacing.vSm,
                        Text('Includes ${formatInr(g.progress.fromRoundups)} from confirmed round-up transfers.',
                            style: AppText.caption),
                      ],
                    ],
                  ),
                ),
    );
  }
}

class _Hero extends StatelessWidget {
  final FinancialGoal goal;

  const _Hero({required this.goal});

  @override
  Widget build(BuildContext context) {
    final p = goal.progress;
    final color = goalStatusColor(p.status);
    return IntelCard(
      color: color,
      child: Row(
        children: [
          SizedBox(
            width: 92,
            height: 92,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 92,
                  height: 92,
                  child: CircularProgressIndicator(
                    value: (p.percent / 100).clamp(0.0, 1.0),
                    strokeWidth: 8,
                    backgroundColor: AppColors.elevated,
                    color: color,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(goal.icon, style: const TextStyle(fontSize: 22)),
                    Text('${p.percent.toStringAsFixed(0)}%', style: AppText.title),
                  ],
                ),
              ],
            ),
          ),
          Spacing.hLg,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ProvenanceChip(Provenance.actual, label: 'Saved'),
                Spacing.vXs,
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(formatInr(p.saved), style: AppText.h1),
                ),
                Text('of ${formatInr(p.target)} · ${formatInr(p.remaining)} to go', style: AppText.caption),
                Spacing.vSm,
                Text(goalStatusLabel(p.status), style: AppText.caption.copyWith(color: color, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanStats extends StatelessWidget {
  final FinancialGoal goal;

  const _PlanStats({required this.goal});

  @override
  Widget build(BuildContext context) {
    final p = goal.progress;
    Widget tile(String label, String value, String? note, Provenance kind) => Expanded(
          child: IntelCard(
            color: AppColors.elevated,
            padding: const EdgeInsets.all(Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppText.caption),
                Spacing.vXs,
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value, style: AppText.title.copyWith(fontSize: 18)),
                ),
                if (note != null) Text(note, style: AppText.caption.copyWith(fontSize: 11)),
                Spacing.vSm,
                ProvenanceChip(kind),
              ],
            ),
          ),
        );
    return Column(
      children: [
        Row(children: [
          tile(
            'Needed per month',
            p.requiredMonthly != null ? formatInr(p.requiredMonthly) : '—',
            p.requiredMonthly != null
                ? 'for ${p.monthsLeft} month${p.monthsLeft == 1 ? '' : 's'}'
                : 'deadline has passed',
            Provenance.actual,
          ),
          Spacing.hMd,
          tile(
            'Your recent pace',
            p.paceMonthly != null ? '${formatInr(p.paceMonthly)}/mo' : 'Too early',
            p.paceMonthly != null ? 'last 3 months' : 'needs 30 days of history',
            Provenance.actual,
          ),
        ]),
        Spacing.vMd,
        Row(children: [
          tile(
            'Likely finish',
            p.projectedCompletion != null ? formatMonthYear(p.projectedCompletion) : '—',
            p.projectedCompletion != null ? 'at your recent pace' : 'not enough pace data',
            Provenance.forecast,
          ),
          Spacing.hMd,
          tile(
            'Plan by now',
            formatInr(p.expectedByNow),
            'on a straight-line plan',
            Provenance.actual,
          ),
        ]),
      ],
    );
  }
}

class _PlanSection extends StatelessWidget {
  final GoalPlan plan;
  final ValueChanged<GoalSuggestion> onApply;

  const _PlanSection({required this.plan, required this.onApply});

  @override
  Widget build(BuildContext context) {
    if (plan.realistic) {
      return InlineNotice(
        icon: Icons.check_circle_outline_rounded,
        color: AppColors.primary,
        message: plan.capacityForGoal != null
            ? 'This plan fits your typical surplus (about ${formatInr(plan.capacityForGoal)}/month available for it).'
            : 'You\'re on plan. Finora will suggest changes if that stops being realistic.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Plan check', trailing: ProvenanceChip(Provenance.suggestion)),
        for (final r in plan.reasons)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline_rounded, size: 14, color: AppColors.warning),
                Spacing.hSm,
                Expanded(child: Text(r, style: AppText.caption.copyWith(color: AppColors.textPrimary))),
              ],
            ),
          ),
        Spacing.vMd,
        for (final s in plan.suggestions) ...[
          IntelCard(
            color: AppColors.gold,
            padding: const EdgeInsets.all(Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title, style: AppText.title),
                Spacing.vXs,
                Text(s.detail, style: AppText.caption),
                if (s.canApply) ...[
                  Spacing.vSm,
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => onApply(s),
                      style: TextButton.styleFrom(foregroundColor: AppColors.gold),
                      child: const Text('Apply', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Spacing.vSm,
        ],
        Text(plan.disclaimer, style: AppText.caption.copyWith(fontSize: 11, color: AppColors.textHint)),
      ],
    );
  }
}

/// Amount (+ optional note) dialog. Returns null when cancelled.
Future<(double, String?)?> _askAmount(BuildContext context,
    {required bool withdraw, required double maxWithdraw}) {
  final amount = TextEditingController();
  final note = TextEditingController();
  final formKey = GlobalKey<FormState>();
  return showDialog<(double, String?)>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(withdraw ? 'Withdraw from goal' : 'Add to goal', style: AppText.title),
      content: Form(
        key: formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: InputDecoration(
                labelText: 'Amount (₹)',
                helperText: withdraw ? 'Up to ${formatInr(maxWithdraw, decimals: 2)}' : null,
              ),
              validator: (v) {
                final n = double.tryParse((v ?? '').trim());
                if (n == null || n <= 0) return 'Enter an amount above ₹0';
                if ((n * 100).round() != n * 100) return 'At most 2 decimal places';
                if (withdraw && n > maxWithdraw + 0.001) return 'More than is saved';
                if (n > 100000000) return 'Maximum is ₹10 crore';
                return null;
              },
            ),
            TextFormField(
              controller: note,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Note (optional)', counterText: ''),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (!formKey.currentState!.validate()) return;
            Navigator.pop(ctx, (double.parse(amount.text.trim()), note.text.trim().isEmpty ? null : note.text.trim()));
          },
          style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: AppColors.textOnPrimary),
          child: Text(withdraw ? 'Withdraw' : 'Add'),
        ),
      ],
    ),
  );
}
