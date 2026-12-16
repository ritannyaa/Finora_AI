import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../constants/app_motion.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_text.dart';
import '../../models/financial_goal_model.dart';
import '../../providers/goals_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/intelligence_widgets.dart';
import 'goal_detail_screen.dart';

/// All financial goals: what's saved, what's needed per month, and status.
class GoalsPlannerScreen extends StatefulWidget {
  const GoalsPlannerScreen({super.key});

  @override
  State<GoalsPlannerScreen> createState() => _GoalsPlannerScreenState();
}

class _GoalsPlannerScreenState extends State<GoalsPlannerScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<GoalsProvider>().fetchGoals());
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<GoalsProvider>();
    return IntelScaffold(
      header: const IntelHeader(title: 'Goals planner', subtitle: 'Plan, save and track your targets'),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showGoalFormSheet(context),
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.textOnPrimary,
        icon: const Icon(Icons.add_rounded),
        label: const Text('New goal', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: RefreshIndicator(
        onRefresh: p.fetchGoals,
        color: AppColors.primary,
        backgroundColor: AppColors.surface,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, 120),
          children: [
            if (p.isLoading && p.goals.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
              )
            else if (p.error != null && p.goals.isEmpty)
              InlineNotice(message: p.error!, color: AppColors.error, icon: Icons.cloud_off_rounded, onRetry: p.fetchGoals)
            else if (p.goals.isEmpty)
              const _EmptyGoals()
            else ...[
              if (p.summary != null) _SummaryCard(summary: p.summary!),
              Spacing.vLg,
              if (p.activeGoals.isNotEmpty) ...[
                const SectionTitle('In progress'),
                for (final g in p.activeGoals) ...[GoalCard(goal: g), Spacing.vMd],
              ],
              if (p.achievedGoals.isNotEmpty) ...[
                Spacing.vSm,
                const SectionTitle('Achieved'),
                for (final g in p.achievedGoals) ...[GoalCard(goal: g), Spacing.vMd],
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyGoals extends StatelessWidget {
  const _EmptyGoals();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 60),
      child: Column(
        children: [
          const Text('🎯', style: TextStyle(fontSize: 48)),
          Spacing.vMd,
          const Text('No goals yet', style: AppText.h2),
          Spacing.vSm,
          Text(
            'Set a target — like ₹1,00,000 for a laptop in 10 months — and Finora works out '
            'how much to save each month and keeps you on track.',
            style: AppText.caption,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final GoalsSummary summary;

  const _SummaryCard({required this.summary});

  @override
  Widget build(BuildContext context) {
    final pct = summary.totalTarget > 0 ? (summary.totalSaved / summary.totalTarget).clamp(0.0, 1.0) : 0.0;
    return IntelCard(
      color: AppColors.gold,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('${summary.activeGoals} active goal${summary.activeGoals == 1 ? '' : 's'}', style: AppText.caption),
              const Spacer(),
              const ProvenanceChip(Provenance.actual),
            ],
          ),
          Spacing.vSm,
          Text('${formatInr(summary.totalSaved)} of ${formatInr(summary.totalTarget)}', style: AppText.h2),
          Spacing.vMd,
          ClipRRect(
            borderRadius: Radii.pillAll,
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 8,
              backgroundColor: AppColors.elevated,
              color: AppColors.gold,
            ),
          ),
          Spacing.vMd,
          Text('Together your goals need about ${formatInr(summary.totalRequiredMonthly)} a month.',
              style: AppText.caption),
        ],
      ),
    );
  }
}

Color goalStatusColor(String status) => switch (status) {
      'achieved' => AppColors.gold,
      'ahead' => AppColors.primaryLight,
      'on_track' => AppColors.primary,
      'behind' => AppColors.warning,
      'overdue' => AppColors.error,
      _ => AppColors.textSecondary,
    };

String goalStatusLabel(String status) => switch (status) {
      'achieved' => 'Achieved',
      'ahead' => 'Ahead of plan',
      'on_track' => 'On track',
      'behind' => 'Behind plan',
      'overdue' => 'Past deadline',
      _ => status,
    };

class GoalCard extends StatelessWidget {
  final FinancialGoal goal;

  const GoalCard({super.key, required this.goal});

  @override
  Widget build(BuildContext context) {
    final p = goal.progress;
    final color = goalStatusColor(p.status);
    return PressableScale(
      onTap: () => Navigator.push(context, AppRoute(builder: (_) => GoalDetailScreen(goalId: goal.id))),
      child: IntelCard(
        color: color,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(goal.icon, style: const TextStyle(fontSize: 26)),
                Spacing.hMd,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(goal.name, style: AppText.title, overflow: TextOverflow.ellipsis),
                      Text('by ${formatMonthYear(goal.targetDate)}${goal.status == 'paused' ? ' · paused' : ''}',
                          style: AppText.caption),
                    ],
                  ),
                ),
                _StatusPill(label: goalStatusLabel(p.status), color: color),
              ],
            ),
            Spacing.vMd,
            ClipRRect(
              borderRadius: Radii.pillAll,
              child: LinearProgressIndicator(
                value: (p.percent / 100).clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: AppColors.elevated,
                color: color,
              ),
            ),
            Spacing.vSm,
            Row(
              children: [
                Text('${formatInr(p.saved)} saved', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                Text('  of ${formatInr(p.target)}', style: AppText.caption),
                const Spacer(),
                Text('${p.percent.toStringAsFixed(0)}%', style: AppText.caption),
              ],
            ),
            if (p.status != 'achieved') ...[
              Spacing.vXs,
              Text(
                p.requiredMonthly != null
                    ? 'Save ${formatInr(p.requiredMonthly)}/month for ${p.monthsLeft} month${p.monthsLeft == 1 ? '' : 's'}'
                    : 'Deadline passed — set a new date for a fresh plan',
                style: AppText.caption.copyWith(color: AppColors.textPrimary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withOpacity(0.16), borderRadius: Radii.pillAll),
      child: Text(label, style: AppText.label.copyWith(color: color, fontSize: 10)),
    );
  }
}

// ==========================================================
// Create / edit sheet
// ==========================================================

/// Calendar months to the deadline, a partial month counting as one —
/// the same rule the server uses. Preview only; the server is authoritative.
int previewMonths(DateTime from, DateTime to) {
  if (!to.isAfter(from)) return 0;
  // 8 Dec -> 8 Oct = 10; 8 Dec -> 7 Oct (9 months + 29 days) = 10; 8 Dec -> 20 Oct = 11
  var months = (to.year - from.year) * 12 + (to.month - from.month);
  if (to.day > from.day) months += 1;
  return months < 1 ? 1 : months;
}

Future<void> showGoalFormSheet(BuildContext context, {FinancialGoal? existing}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
    builder: (_) => _GoalForm(existing: existing),
  );
}

class _GoalForm extends StatefulWidget {
  final FinancialGoal? existing;

  const _GoalForm({this.existing});

  @override
  State<_GoalForm> createState() => _GoalFormState();
}

class _GoalFormState extends State<_GoalForm> {
  static const _icons = ['🎯', '💻', '📱', '🏠', '🚗', '✈️', '🎓', '💍', '🏥', '🎁'];
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name = TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController _target = TextEditingController(
      text: widget.existing != null ? widget.existing!.targetAmount.toStringAsFixed(0) : '');
  late final TextEditingController _initial = TextEditingController(
      text: widget.existing != null && widget.existing!.initialAmount > 0
          ? widget.existing!.initialAmount.toStringAsFixed(0)
          : '');
  late String _icon = widget.existing?.icon ?? '🎯';
  late DateTime? _date = widget.existing?.targetDate;
  late int _priority = widget.existing?.priority ?? 3;
  bool _saving = false;

  bool get _editing => widget.existing != null;

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _initial.dispose();
    super.dispose();
  }

  double? _num(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '').trim());

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime(now.year, now.month + 6, now.day),
      firstDate: now.add(const Duration(days: 1)),
      lastDate: DateTime(now.year + 30, now.month, now.day),
      helpText: 'Reach this goal by',
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (_date == null) {
      AppSnackBar.warning(context, 'Pick a target date');
      return;
    }
    setState(() => _saving = true);
    final provider = context.read<GoalsProvider>();
    try {
      if (_editing) {
        await provider.updateGoal(widget.existing!.id, {
          'name': _name.text.trim(),
          'icon': _icon,
          'target_amount': _num(_target),
          'target_date': _date,
          'initial_amount': _num(_initial) ?? 0,
          'priority': _priority,
        });
      } else {
        await provider.createGoal(
          name: _name.text.trim(),
          targetAmount: _num(_target)!,
          targetDate: _date!,
          icon: _icon,
          initialAmount: _num(_initial) ?? 0,
          priority: _priority,
        );
      }
      if (!mounted) return;
      Navigator.pop(context);
      AppSnackBar.success(context, _editing ? 'Goal updated' : 'Goal created');
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = _num(_target);
    final initial = _num(_initial) ?? 0;
    final months = _date != null ? previewMonths(DateTime.now(), _date!) : null;
    final monthly = (target != null && months != null && months > 0 && target > initial)
        ? (target - initial) / months
        : null;

    return Padding(
      padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg,
          MediaQuery.of(context).viewInsets.bottom + Spacing.xl),
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_editing ? 'Edit goal' : 'New goal', style: AppText.h2),
              Spacing.vLg,
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final i in _icons)
                      GestureDetector(
                        onTap: () => setState(() => _icon = i),
                        child: Container(
                          width: 44,
                          margin: const EdgeInsets.only(right: Spacing.sm),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: i == _icon ? AppColors.primary.withOpacity(0.2) : AppColors.elevated,
                            borderRadius: Radii.mdAll,
                            border: Border.all(color: i == _icon ? AppColors.primary : Colors.transparent),
                          ),
                          child: Text(i, style: const TextStyle(fontSize: 22)),
                        ),
                      ),
                  ],
                ),
              ),
              Spacing.vMd,
              TextFormField(
                controller: _name,
                maxLength: 60,
                style: AppText.body,
                decoration: _dec('Goal name', 'e.g. New laptop'),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Give your goal a name' : null,
              ),
              TextFormField(
                controller: _target,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                style: AppText.body,
                decoration: _dec('Target amount (₹)', 'e.g. 100000'),
                onChanged: (_) => setState(() {}),
                validator: (v) {
                  final n = _num(_target);
                  if (n == null || n <= 0) return 'Enter an amount above ₹0';
                  if (n > 100000000) return 'Maximum is ₹10 crore';
                  return null;
                },
              ),
              Spacing.vMd,
              TextFormField(
                controller: _initial,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                style: AppText.body,
                decoration: _dec('Already saved (optional)', '0'),
                onChanged: (_) => setState(() {}),
                validator: (v) {
                  final n = _num(_initial);
                  if (v != null && v.trim().isNotEmpty && (n == null || n < 0)) return 'Enter a valid amount';
                  return null;
                },
              ),
              Spacing.vMd,
              PressableScale(
                onTap: _pickDate,
                child: InputDecorator(
                  decoration: _dec('Target date', null),
                  child: Text(_date == null ? 'Choose a date' : '${formatMonthYear(_date)} (${formatShortDate(_date)})',
                      style: AppText.body.copyWith(color: _date == null ? AppColors.textHint : null)),
                ),
              ),
              Spacing.vMd,
              Text('Priority', style: AppText.caption),
              Spacing.vXs,
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 1, label: Text('High')),
                  ButtonSegment(value: 3, label: Text('Normal')),
                  ButtonSegment(value: 5, label: Text('Low')),
                ],
                selected: {_priority <= 2 ? 1 : (_priority >= 4 ? 5 : 3)},
                onSelectionChanged: (s) => setState(() => _priority = s.first),
                showSelectedIcon: false,
              ),
              if (monthly != null) ...[
                Spacing.vLg,
                IntelCard(
                  color: AppColors.primary,
                  padding: const EdgeInsets.all(Spacing.md),
                  child: Row(
                    children: [
                      const Icon(Icons.calculate_outlined, color: AppColors.primaryLight),
                      Spacing.hMd,
                      Expanded(
                        child: Text(
                          'About ${formatInr(monthly)}/month for $months month${months == 1 ? '' : 's'} '
                          '(final figure calculated by Finora)',
                          style: AppText.caption.copyWith(color: AppColors.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Spacing.vLg,
              FilledButton(
                onPressed: _saving ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textOnPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_editing ? 'Save changes' : 'Create goal',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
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
