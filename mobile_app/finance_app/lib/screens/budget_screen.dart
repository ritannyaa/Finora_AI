import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../constants/app_categories.dart';
import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text.dart';
import '../providers/budget_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/savings_provider.dart';
import '../models/budget_model.dart';
import '../models/subscription_model.dart';
import '../services/notification_service.dart';
import '../services/reminder_preferences_service.dart';
import '../widgets/animated_number.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/glass_confirm_dialog.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_icon_button.dart';
import '../widgets/shimmer.dart';
import '../widgets/skeleton.dart';
import 'budget_setup_screen.dart';
import '../widgets/finora_ai_icon.dart';

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key});

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<BudgetProvider>().fetchStatus();
      context.read<SubscriptionProvider>().fetchAll();
    });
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
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Budget', style: AppText.h1),
                          SizedBox(height: 2),
                          Text(
                            'Spending limits & subscriptions',
                            style: AppText.caption,
                          ),
                        ],
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.refresh_rounded,
                      onTap: () {
                        context.read<BudgetProvider>().fetchStatus();
                        context.read<SubscriptionProvider>().fetchAll();
                      },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                      16, 8, 16, Spacing.navBarClearance(context)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ============ BUDGET SECTION ============
                      Consumer<BudgetProvider>(
                        builder: (context, provider, _) {
                          if (provider.isLoading) {
                            return const _BudgetSkeleton();
                          }

                          if (!provider.hasBudget) {
                            final cf = provider.status?.cashFlow;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _BudgetEmptyState(),
                                if (cf != null) ...[
                                  const SizedBox(height: 16),
                                  _CashFlowCard(cashFlow: cf),
                                ],
                              ],
                            );
                          }

                          return _BudgetSection(status: provider.status!);
                        },
                      ),

                      const SizedBox(height: 32),

                      // ============ DIVIDER ============
                      Container(
                        height: 1,
                        color: AppColors.divider,
                      ),

                      const SizedBox(height: 32),

                      // ============ NOTIFICATION PREFERENCES SECTION ============
                      const _SectionHeader(
                        title: 'Notification Preferences',
                        subtitle: 'Milestones & reminders, your way',
                      ),
                      const SizedBox(height: 16),

                      const _NotificationPreferencesCard(),

                      const SizedBox(height: 32),

                      // ============ DIVIDER ============
                      Container(
                        height: 1,
                        color: AppColors.divider,
                      ),

                      const SizedBox(height: 32),

                      // ============ SUBSCRIPTIONS SECTION ============
                      const _SectionHeader(
                        title: 'Subscription Killer',
                        subtitle: 'AI-powered recurring payment manager',
                      ),
                      const SizedBox(height: 16),

                      Consumer<SubscriptionProvider>(
                        builder: (context, provider, _) {
                          if (provider.isLoading) {
                            return const _SubscriptionsSkeleton();
                          }

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _SavingsCard(savings: provider.savings),
                              const SizedBox(height: 16),
                              if (provider.activeSubscriptions.isEmpty &&
                                  provider.unconfirmedSubscriptions.isEmpty &&
                                  provider.cancelledSubscriptions.isEmpty &&
                                  provider.dismissedSubscriptions.isEmpty)
                                _SubscriptionEmptyState(
                                  onDetect: () =>
                                      provider.detectSubscriptions(),
                                  isDetecting: provider.isDetecting,
                                )
                              else
                                _SubscriptionsList(provider: provider),
                            ],
                          );
                        },
                      ),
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
}

// ============ BUDGET WIDGETS ============

class _BudgetEmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 16,
      tintOpacityStart: 0.12,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.16,
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const FinoraAiIcon(color: Colors.white, size: 40),
          ),
          const SizedBox(height: 16),
          const Text(
            'Set Your Monthly Budget',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'AI will suggest a personalized budget based on your profile',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => Navigator.push(
                context,
                AppRoute(builder: (_) => const BudgetSetupScreen()),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.textOnPrimary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const FinoraAiIcon(),
              label: const Text('Generate AI Budget',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}

class _BudgetSkeleton extends StatelessWidget {
  const _BudgetSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SkeletonBox(width: 140, height: 22),
              SkeletonBox(width: 50, height: 16),
            ],
          ),
          Spacing.vSm,
          const SkeletonBox(width: 200, height: 13),
          Spacing.vLg,
          const SkeletonCard(
            borderRadius: Radii.xlAll,
            padding: EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 100, height: 11),
                Spacing.vMd,
                SkeletonBox(width: 140, height: 32),
                Spacing.vLg,
                SkeletonBox(height: 10, borderRadius: Radii.smAll),
                Spacing.vLg,
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    SkeletonBox(width: 120, height: 14),
                    SkeletonBox(width: 90, height: 14),
                  ],
                ),
              ],
            ),
          ),
          Spacing.vLg,
          const SkeletonBox(width: 100, height: 16),
          Spacing.vMd,
          ...List.generate(
            3,
            (i) => const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: SkeletonCard(
                padding: EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SkeletonBox(width: 90, height: 14),
                        Spacer(),
                        SkeletonBox(width: 60, height: 14),
                      ],
                    ),
                    Spacing.vSm,
                    SkeletonBox(height: 6, borderRadius: Radii.xsAll),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubscriptionsSkeleton extends StatelessWidget {
  const _SubscriptionsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonCard(
            borderRadius: Radii.xlAll,
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonBox(width: 160, height: 11),
                Spacing.vSm,
                const SkeletonBox(width: 130, height: 34),
                Spacing.vLg,
                Row(
                  children: [
                    Expanded(child: _statBone()),
                    Expanded(child: _statBone()),
                    Expanded(child: _statBone()),
                  ],
                ),
              ],
            ),
          ),
          Spacing.vLg,
          ...List.generate(
            2,
            (i) => const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: SkeletonCard(
                padding: EdgeInsets.all(14),
                child: Row(
                  children: [
                    SkeletonCircle(size: 24),
                    Spacing.hMd,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: 100, height: 13),
                          Spacing.vXs,
                          SkeletonBox(width: 70, height: 11),
                        ],
                      ),
                    ),
                    SkeletonBox(width: 50, height: 14),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Widget _statBone() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SkeletonBox(width: 30, height: 16),
        Spacing.vXs,
        SkeletonBox(width: 50, height: 10),
      ],
    );
  }
}

class _BudgetSection extends StatelessWidget {
  final BudgetStatus status;

  const _BudgetSection({required this.status});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${status.monthName} ${status.year}',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            TextButton.icon(
              onPressed: () => Navigator.push(
                context,
                AppRoute(builder: (_) => const BudgetSetupScreen()),
              ),
              icon: const Icon(Icons.edit, size: 16, color: AppColors.primary),
              label: const Text('Edit',
                  style: TextStyle(color: AppColors.primary)),
            ),
          ],
        ),
        Text(
          'Day ${status.currentDay} of ${status.daysInMonth} • ${status.daysLeft} days left',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 16),
        if (status.total != null) _TotalBudgetCard(total: status.total!),
        if (status.cashFlow != null) ...[
          const SizedBox(height: 16),
          _CashFlowCard(cashFlow: status.cashFlow!),
        ],
        const SizedBox(height: 16),
        const Text(
          'Categories',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        ...status.categories.map((cat) => _CategoryBudgetCard(category: cat)),
      ],
    );
  }
}

class _TotalBudgetCard extends StatelessWidget {
  IconData _statusIcon(String status) {
    switch (status) {
      case 'over_budget': return Icons.warning_amber_rounded;
      case 'warning': return Icons.trending_up;
      case 'on_track': return Icons.check_circle_outline;
      case 'under_spending': return Icons.eco;
      case 'good': return Icons.check_circle_outline;
      default: return Icons.help_outline;
    }
  }

  final CategoryBudget total;

  const _TotalBudgetCard({required this.total});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.xlAll,
      blurSigma: 20,
      tintOpacityStart: 0.30,
      tintOpacityEnd: 0.10,
      borderOpacity: 0.18,
      boxShadow: AppShadows.coloredGlow(AppColors.primary, opacity: 0.12),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'TOTAL BUDGET',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AnimatedNumber(
                value: total.spent,
                formatter: (v) => '₹${v.toStringAsFixed(0)}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  ' / ₹${total.monthlyLimit.toStringAsFixed(0)}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(
                begin: 0, end: (total.percentageUsed / 100).clamp(0.0, 1.0)),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (context, animatedProgress, _) => ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: animatedProgress,
                minHeight: 10,
                backgroundColor: Colors.white.withOpacity(0.2),
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(_statusIcon(total.status), size: 18, color: Colors.white),
                  const SizedBox(width: 8),
                  Text(
                    total.statusMessage,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Text(
                'Safe: ₹${total.dailySafeLimit.toStringAsFixed(0)}/day',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ============ CASH FLOW (income, fixed vs variable, bills, buffer) ============

const _monthAbbr = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _shortDate(DateTime d) => '${d.day} ${_monthAbbr[d.month - 1]}';
String _rupees(double v) => '₹${v.toStringAsFixed(0)}';

class _CashFlowCard extends StatelessWidget {
  final CashFlow cashFlow;

  const _CashFlowCard({required this.cashFlow});

  void _openSettings(BuildContext context) => Navigator.push(
        context,
        AppRoute(builder: (_) => const BudgetSetupScreen(focusCashFlow: true)),
      );

  Widget _line(String label, String value, {Color? color, String? note}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppText.body),
                if (note != null) Text(note, style: AppText.caption.copyWith(fontSize: 11)),
              ],
            ),
          ),
          Text(value,
              style: AppText.body.copyWith(fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cf = cashFlow;
    final short = cf.shortfall > 0;
    final accent = !cf.hasEstimate ? AppColors.info : (short ? AppColors.error : AppColors.primary);

    String? basisNote;
    if (cf.basis == 'balance' && cf.balance != null) {
      basisNote = 'From your balance ${_rupees(cf.balance!)}'
          '${cf.balanceAsOf != null ? ' (as of ${_shortDate(cf.balanceAsOf!)}${cf.balanceSource == 'manual' ? ', entered by you' : ''})' : ''}';
    } else if (cf.basis == 'income') {
      basisNote = 'Based on expected income — add your balance for a sharper number';
    }

    return GlassContainer(
      color: accent,
      borderRadius: Radii.xlAll,
      blurSigma: 16,
      tintOpacityStart: 0.14,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.16,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('SAFE TO SPEND',
                    style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2)),
              ),
              GestureDetector(
                onTap: () => _openSettings(context),
                child: const Icon(Icons.tune, size: 18, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!cf.hasEstimate) ...[
            Text(cf.message ?? 'Add your income or current balance to see this.',
                style: AppText.body),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => _openSettings(context),
              child: const Text('Set up cash flow'),
            ),
          ] else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                AnimatedNumber(
                  value: cf.disposable ?? 0,
                  formatter: (v) => _rupees(v),
                  style: const TextStyle(
                      color: AppColors.textPrimary, fontSize: 30, fontWeight: FontWeight.bold),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 5, left: 8),
                  child: Text(
                    '≈ ${_rupees(cf.safeDaily ?? 0)}/day for ${cf.daysRemaining} days',
                    style: AppText.caption,
                  ),
                ),
              ],
            ),
            if (basisNote != null) ...[
              const SizedBox(height: 4),
              Text(basisNote, style: AppText.caption.copyWith(fontSize: 11)),
            ],
            if (cf.balanceStale)
              Text('Balance is over a week old — import a recent statement or update it.',
                  style: AppText.caption.copyWith(fontSize: 11, color: AppColors.warning)),
            if (short) ...[
              const SizedBox(height: 8),
              Text('Short by ${_rupees(cf.shortfall)} for bills and your buffer before '
                  '${cf.periodEnd != null ? _shortDate(cf.periodEnd!) : 'month end'}.',
                  style: AppText.body.copyWith(color: AppColors.error)),
            ],
          ],
          const SizedBox(height: 12),
          Divider(color: AppColors.divider.withOpacity(0.6), height: 1),
          const SizedBox(height: 8),
          if (cf.expectedIncome != null)
            _line(
              'Income',
              '${_rupees(cf.incomeReceived)} / ${_rupees(cf.expectedIncome!)}',
              note: cf.nextIncomeDate != null
                  ? 'Next expected ${_shortDate(cf.nextIncomeDate!)}'
                      '${cf.payDaySource == 'detected' ? ' (from your salary credits)' : ''}'
                  : 'Set your pay day to plan until payday',
            ),
          _line('Fixed costs paid', _rupees(cf.fixedPaid),
              note: 'Confirmed subscriptions & bills this month'),
          _line('Bills still due', _rupees(cf.fixedUpcoming),
              color: cf.fixedUpcoming > 0 ? AppColors.warning : null),
          _line('Everyday spending', _rupees(cf.variableSpent),
              note: 'Card bill payments & savings transfers not counted twice'),
          _line(
            'Emergency buffer',
            cf.bufferConfigured ? _rupees(cf.emergencyBuffer) : 'Not set',
            color: cf.bufferConfigured ? null : AppColors.textHint,
          ),
          if (cf.upcomingBills.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Upcoming bills',
                style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            for (final b in cf.upcomingBills.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      b.kind == 'bill' ? Icons.receipt_long : Icons.autorenew,
                      size: 16,
                      color: b.isOverdue ? AppColors.warning : AppColors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(b.name, style: AppText.body, overflow: TextOverflow.ellipsis)),
                    Text(
                      b.dueDate == null
                          ? ''
                          : b.isOverdue
                              ? 'due ${_shortDate(b.dueDate!)}'
                              : _shortDate(b.dueDate!),
                      style: AppText.caption.copyWith(
                          color: b.isOverdue ? AppColors.warning : null),
                    ),
                    const SizedBox(width: 12),
                    Text(_rupees(b.amount),
                        style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _CategoryBudgetCard extends StatelessWidget {
  final CategoryBudget category;

  const _CategoryBudgetCard({required this.category});

  IconData get _icon => AppCategories.icon(category.category.toLowerCase());

  Color get _progressColor {
    if (category.status == 'over_budget') return AppColors.error;
    if (category.status == 'warning') return AppColors.warning;
    return AppColors.primary;
  }

  @override
  Widget build(BuildContext context) {
    final categoryName = AppCategories.label(category.category.toLowerCase());

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlassContainer(
        color: AppColors.primary,
        borderRadius: Radii.mdAll,
        blurSigma: 8,
        tintOpacityStart: 0.06,
        tintOpacityEnd: 0.02,
        borderOpacity: 0.10,
        padding: const EdgeInsets.all(14),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_icon, size: 20, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  categoryName,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              AnimatedNumber(
                value: category.spent,
                formatter: (v) =>
                    '₹${v.toStringAsFixed(0)}/${category.monthlyLimit.toStringAsFixed(0)}',
                style: TextStyle(
                  color: _progressColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(
                begin: 0, end: (category.percentageUsed / 100).clamp(0.0, 1.0)),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (context, animatedProgress, _) => ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: animatedProgress,
                minHeight: 6,
                backgroundColor: AppColors.elevated,
                valueColor: AlwaysStoppedAnimation<Color>(_progressColor),
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

// ============ SUBSCRIPTION WIDGETS ============

class _SectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const _SectionHeader({
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

class _SavingsCard extends StatelessWidget {
  final SubscriptionSavings savings;

  const _SavingsCard({required this.savings});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.xlAll,
      blurSigma: 20,
      tintOpacityStart: 0.30,
      tintOpacityEnd: 0.10,
      borderOpacity: 0.18,
      boxShadow: AppShadows.coloredGlow(AppColors.primary, opacity: 0.12),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'MONTHLY SUBSCRIPTIONS',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          AnimatedNumber(
            value: savings.monthlyActive,
            formatter: (v) => '₹${v.toStringAsFixed(0)}',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 36,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Active',
                  value: savings.totalActive.toDouble(),
                  formatter: (v) => v.toStringAsFixed(0),
                ),
              ),
              Expanded(
                child: _Stat(
                  label: 'Cancelled',
                  value: savings.totalCancelled.toDouble(),
                  formatter: (v) => v.toStringAsFixed(0),
                ),
              ),
              Expanded(
                child: _Stat(
                  label: 'Saved/year',
                  value: savings.annualSavings,
                  formatter: (v) => '₹${v.toStringAsFixed(0)}',
                ),
              ),
            ],
          ),
          if (savings.needsConfirmation > 0) ...[
            const SizedBox(height: 12),
            Text(
              '${savings.needsConfirmation} more '
              '(₹${savings.monthlyUnconfirmed.toStringAsFixed(0)}/mo) waiting for you to confirm — not counted above',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final double value;
  final String Function(double) formatter;

  const _Stat({
    required this.label,
    required this.value,
    required this.formatter,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedNumber(
          value: value,
          formatter: formatter,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}

class _SubscriptionEmptyState extends StatelessWidget {
  final VoidCallback onDetect;
  final bool isDetecting;

  const _SubscriptionEmptyState({required this.onDetect, required this.isDetecting});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 16,
      tintOpacityStart: 0.12,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.16,
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          const Icon(Icons.refresh, color: AppColors.primary, size: 40),
          const SizedBox(height: 12),
          const Text(
            'No subscriptions detected',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Scan your transactions to find recurring payments',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: isDetecting ? null : onDetect,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.textOnPrimary,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: isDetecting
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: AppColors.textOnPrimary, strokeWidth: 2))
                  : const Icon(Icons.search, size: 18),
              label: Text(isDetecting ? 'Scanning...' : 'Detect Subscriptions'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubscriptionsList extends StatelessWidget {
  final SubscriptionProvider provider;

  const _SubscriptionsList({required this.provider});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Active Subscriptions',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            TextButton.icon(
              onPressed: provider.isDetecting
                  ? null
                  : () => provider.detectSubscriptions(),
              icon: Icon(
                provider.isDetecting ? Icons.hourglass_empty : Icons.refresh,
                color: AppColors.primary,
                size: 14,
              ),
              label: const Text('Rescan',
                  style: TextStyle(color: AppColors.primary, fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (provider.activeSubscriptions.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'Nothing confirmed yet — review the detections below.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
          ),
        ...provider.activeSubscriptions.map(
          (sub) => _SubscriptionCard(subscription: sub, provider: provider),
        ),
        if (provider.unconfirmedSubscriptions.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Needs confirmation (${provider.unconfirmedSubscriptions.length})',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'These repeat, but we are not sure they are subscriptions. '
            'They are left out of your fixed costs until you confirm.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 8),
          ...provider.unconfirmedSubscriptions.map(
            (sub) => _SubscriptionCard(subscription: sub, provider: provider),
          ),
        ],
        if (provider.cancelledSubscriptions.isNotEmpty) ...[
          const SizedBox(height: 16),
          PressableScale(
            onTap: provider.toggleShowCancelled,
            child: Row(
              children: [
                Text(
                  'Cancelled (${provider.cancelledSubscriptions.length})',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  provider.showCancelled
                      ? Icons.expand_less
                      : Icons.expand_more,
                  color: AppColors.textPrimary,
                ),
              ],
            ),
          ),
          if (provider.showCancelled) ...[
            const SizedBox(height: 8),
            ...provider.cancelledSubscriptions.map(
              (sub) =>
                  _SubscriptionCard(subscription: sub, provider: provider),
            ),
          ],
        ],
        if (provider.dismissedSubscriptions.isNotEmpty) ...[
          const SizedBox(height: 16),
          PressableScale(
            onTap: provider.toggleShowDismissed,
            child: Row(
              children: [
                Text(
                  'Not subscriptions (${provider.dismissedSubscriptions.length})',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  provider.showDismissed ? Icons.expand_less : Icons.expand_more,
                  color: AppColors.textPrimary,
                ),
              ],
            ),
          ),
          if (provider.showDismissed) ...[
            const SizedBox(height: 8),
            ...provider.dismissedSubscriptions.map(
              (sub) => _SubscriptionCard(subscription: sub, provider: provider),
            ),
          ],
        ],
      ],
    );
  }
}

class _SubscriptionCard extends StatefulWidget {
  final SubscriptionModel subscription;
  final SubscriptionProvider provider;

  const _SubscriptionCard({
    required this.subscription,
    required this.provider,
  });

  @override
  State<_SubscriptionCard> createState() => _SubscriptionCardState();
}

class _SubscriptionCardState extends State<_SubscriptionCard> {
  bool _loadingVerdict = false;

  Color get _verdictColor {
    switch (widget.subscription.aiVerdict) {
      case 'keep': return AppColors.success;
      case 'review': return AppColors.warning;
      case 'cancel': return AppColors.error;
      default: return AppColors.textSecondary;
    }
  }

  String get _verdictLabel {
    switch (widget.subscription.aiVerdict) {
      case 'keep': return 'Keep';
      case 'review': return 'Review';
      case 'cancel': return 'Cancel';
      default: return 'AI Verdict';
    }
  }

  Future<void> _getVerdict() async {
    setState(() => _loadingVerdict = true);
    await widget.provider.getAIVerdict(widget.subscription.id);
    if (mounted) setState(() => _loadingVerdict = false);
  }

  Future<void> _cancelSubscription() async {
    final confirm = await showGlassConfirmDialog(
      context,
      title: 'Cancel ${widget.subscription.displayName}?',
      message: 'Mark as cancelled. You can restore it later.',
      confirmLabel: 'Yes, cancel',
      cancelLabel: 'Keep it',
      icon: Icons.cancel_outlined,
    );

    if (confirm && mounted) {
      await widget.provider.cancelSubscription(widget.subscription.id);
      if (mounted) {
        AppSnackBar.success(context, 'Cancelled ${widget.subscription.displayName}');
      }
    }
  }

  bool _deciding = false;

  Future<void> _decide({required bool confirm}) async {
    final sub = widget.subscription;
    setState(() => _deciding = true);
    final ok = confirm
        ? await widget.provider.confirmSubscription(sub.id)
        : await widget.provider.dismissSubscription(sub.id);
    if (!mounted) return;
    setState(() => _deciding = false);
    if (!ok) {
      AppSnackBar.error(context, 'Could not update ${sub.displayName} — check the server is running');
      return;
    }
    // A confirmed subscription now counts as a fixed cost (and a dismissed
    // one stops counting), so the cash-flow card must update too.
    context.read<BudgetProvider>().fetchStatus(silent: true);
    if (confirm) {
      AppSnackBar.success(context, '${sub.displayName} confirmed — now counted in your fixed costs');
    } else {
      AppSnackBar.info(context, '${sub.displayName} hidden. Undo it under "Not subscriptions".');
    }
  }

  Color _severityColor(String severity) {
    switch (severity) {
      case 'high': return AppColors.error;
      case 'medium': return AppColors.warning;
      default: return AppColors.info;
    }
  }

  String get _subtitle {
    final sub = widget.subscription;
    final parts = <String>[
      '₹${sub.estimatedAmount.toStringAsFixed(0)} · ${sub.intervalLabel}',
      if (sub.isBill) 'Bill',
    ];
    final next = DateTime.tryParse(sub.nextExpectedDate ?? '');
    if (!sub.isCancelled && next != null) parts.add('next ${_shortDate(next)}');
    return parts.join(' · ');
  }

  Widget _decisionButtons() {
    return Row(
      children: [
        Expanded(
          child: ElevatedButton.icon(
            onPressed: _deciding ? null : () => _decide(confirm: true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.success.withOpacity(0.15),
              foregroundColor: AppColors.success,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.check, size: 14),
            label: const Text('Confirm', style: TextStyle(fontSize: 12)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _deciding ? null : () => _decide(confirm: false),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
              side: const BorderSide(color: AppColors.textSecondary),
              padding: const EdgeInsets.symmetric(vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.block, size: 14),
            label: const Text('Not a subscription', style: TextStyle(fontSize: 12)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final sub = widget.subscription;
    final risks = sub.isCancelled ? const <SubscriptionAlert>[] : sub.riskAlerts;

    final content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(sub.icon, size: 24, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sub.displayName,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        decoration: sub.isCancelled ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    Text(
                      _subtitle,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '₹${sub.monthlyEquivalent.toStringAsFixed(0)}/mo',
                    style: TextStyle(
                      color: sub.isCancelled ? AppColors.textSecondary : AppColors.primary,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (!sub.isCancelled)
                    Text(
                      sub.confidenceLabel,
                      style: TextStyle(
                        color: sub.isConfirmed || (sub.confidence ?? 0) >= 0.7
                            ? AppColors.success
                            : AppColors.warning,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (risks.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: risks.map((a) {
                final c = _severityColor(a.severity);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: c.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: c.withOpacity(0.4)),
                  ),
                  child: Text(
                    a.label,
                    style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.w600),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            ...risks.where((a) => a.severity != 'low').map(
                  (a) => Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      a.message,
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
                    ),
                  ),
                ),
          ],
          if (sub.aiReasoning != null && sub.aiReasoning!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _verdictColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: _verdictColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _verdictLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      sub.aiReasoning!,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (sub.isDismissed)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _deciding ? null : () => _decide(confirm: true),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.primary),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.undo, size: 14),
                label: const Text('It is a subscription — track it', style: TextStyle(fontSize: 12)),
              ),
            )
          else if (sub.needsConfirmation)
            _decisionButtons()
          else
          Row(
            children: [
              if (!sub.isCancelled && sub.aiVerdict == null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _loadingVerdict ? null : _getVerdict,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: _loadingVerdict
                        ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(color: AppColors.primary, strokeWidth: 2))
                        : const FinoraAiIcon(size: 14),
                    label: Text(_loadingVerdict ? 'Thinking...' : 'AI Verdict',
                        style: const TextStyle(fontSize: 12)),
                  ),
                ),
              if (sub.aiVerdict != null && !sub.isCancelled) const SizedBox(width: 0),
              if (!sub.isCancelled)
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _cancelSubscription,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.error.withOpacity(0.15),
                      foregroundColor: AppColors.error,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.cancel_outlined, size: 14),
                    label: const Text('Cancel', style: TextStyle(fontSize: 12)),
                  ),
                )
              else
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => widget.provider.restoreSubscription(sub.id),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success.withOpacity(0.15),
                      foregroundColor: AppColors.success,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.restore, size: 14),
                    label: const Text('Restore', style: TextStyle(fontSize: 12)),
                  ),
                ),
            ],
          ),
        ],
      );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: sub.isCancelled
          ? Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.error.withOpacity(0.3)),
              ),
              child: content,
            )
          : GlassContainer(
              color: AppColors.primary,
              borderRadius: Radii.mdAll,
              blurSigma: 8,
              tintOpacityStart: 0.06,
              tintOpacityEnd: 0.02,
              borderOpacity: 0.10,
              padding: const EdgeInsets.all(14),
              child: content,
            ),
    );
  }
}

// ==========================================================
// NOTIFICATION PREFERENCES — replaces the old hidden "Test
// Notification" / "Send Reminders" menu items with a visible section
// the user can actually customize: a repeating savings milestone
// alert, and a scheduled daily/weekly/monthly reminder.
// ==========================================================
class _NotificationPreferencesCard extends StatefulWidget {
  const _NotificationPreferencesCard();

  @override
  State<_NotificationPreferencesCard> createState() =>
      _NotificationPreferencesCardState();
}

class _NotificationPreferencesCardState
    extends State<_NotificationPreferencesCard> {
  bool _loaded = false;

  bool _milestoneEnabled = false;
  final _milestoneCtrl = TextEditingController();

  bool _reminderEnabled = false;
  String _frequency = 'daily';
  int _hour = 20;
  int _minute = 0;
  int _weekday = DateTime.monday;
  final _dayOfMonthCtrl = TextEditingController(text: '1');

  bool _checkingRenewals = false;

  static const _weekdayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _milestoneCtrl.dispose();
    _dayOfMonthCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final milestoneEnabled = await ReminderPreferencesService.getMilestoneEnabled();
    final milestoneAmount = await ReminderPreferencesService.getMilestoneAmount();
    final reminderEnabled = await ReminderPreferencesService.getReminderEnabled();
    final frequency = await ReminderPreferencesService.getReminderFrequency();
    final hour = await ReminderPreferencesService.getReminderHour();
    final minute = await ReminderPreferencesService.getReminderMinute();
    final weekday = await ReminderPreferencesService.getReminderWeekday();
    final dayOfMonth = await ReminderPreferencesService.getReminderDayOfMonth();

    if (!mounted) return;
    setState(() {
      _milestoneEnabled = milestoneEnabled;
      _milestoneCtrl.text = milestoneAmount.toStringAsFixed(0);
      _reminderEnabled = reminderEnabled;
      _frequency = frequency;
      _hour = hour;
      _minute = minute;
      _weekday = weekday;
      _dayOfMonthCtrl.text = dayOfMonth.toString();
      _loaded = true;
    });
  }

  Future<void> _onMilestoneToggle(bool value) async {
    setState(() => _milestoneEnabled = value);
    await ReminderPreferencesService.setMilestoneEnabled(value);

    // First-ever enable: arm the baseline at the current total (floored
    // to the nearest milestone) so switching this on doesn't immediately
    // fire a burst of notifications backfilling savings already made —
    // only genuinely new progress from here on out counts.
    if (value) {
      final alreadyArmed = await ReminderPreferencesService.getLastMilestoneNotified();
      final amount = double.tryParse(_milestoneCtrl.text.trim()) ?? 0;
      if (alreadyArmed == 0 && amount > 0 && mounted) {
        final currentTotal = context.read<SavingsProvider>().summary?.allTime.totalSaved ?? 0;
        final floored = currentTotal - (currentTotal % amount);
        if (floored > 0) {
          await ReminderPreferencesService.setLastMilestoneNotified(floored);
        }
      }
    }
  }

  Future<void> _onMilestoneAmountChanged(String text) async {
    final amount = double.tryParse(text.trim());
    if (amount != null && amount > 0) {
      await ReminderPreferencesService.setMilestoneAmount(amount);
    }
  }

  Future<void> _onReminderToggle(bool value) async {
    setState(() => _reminderEnabled = value);
    if (value) {
      await _applySchedule();
    } else {
      await NotificationService.cancelRecurringReminder();
    }
  }

  Future<void> _applySchedule() async {
    await ReminderPreferencesService.setReminderEnabled(true);
    await ReminderPreferencesService.setReminderFrequency(_frequency);
    await ReminderPreferencesService.setReminderTime(_hour, _minute);
    await ReminderPreferencesService.setReminderWeekday(_weekday);
    final dayOfMonth = int.tryParse(_dayOfMonthCtrl.text.trim())?.clamp(1, 28) ?? 1;
    await ReminderPreferencesService.setReminderDayOfMonth(dayOfMonth);

    await NotificationService.scheduleRecurringReminder(
      frequency: _frequency,
      hour: _hour,
      minute: _minute,
      weekday: _weekday,
      dayOfMonth: dayOfMonth,
    );
  }

  Future<void> _pickTime() async {
    final picked = await showModalBottomSheet<TimeOfDay>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.5),
      isScrollControlled: true,
      builder: (context) => _TimePickerSheet(initial: TimeOfDay(hour: _hour, minute: _minute)),
    );
    if (picked == null) return;
    setState(() {
      _hour = picked.hour;
      _minute = picked.minute;
    });
    if (_reminderEnabled) await _applySchedule();
  }

  Future<void> _setFrequency(String frequency) async {
    setState(() => _frequency = frequency);
    if (_reminderEnabled) await _applySchedule();
  }

  Future<void> _setWeekday(int weekday) async {
    setState(() => _weekday = weekday);
    if (_reminderEnabled) await _applySchedule();
  }

  Future<void> _checkRenewalsNow() async {
    setState(() => _checkingRenewals = true);
    try {
      final provider = context.read<SubscriptionProvider>();
      await provider.fetchAll();
      final count = await NotificationService.sendAllPendingReminders(
        provider.activeSubscriptions,
      );
      if (mounted) {
        if (count > 0) {
          AppSnackBar.success(
              context, 'Sent $count renewal reminder${count == 1 ? '' : 's'}');
        } else {
          AppSnackBar.info(context, 'No subscriptions renewing in the next 7 days');
        }
      }
    } finally {
      if (mounted) setState(() => _checkingRenewals = false);
    }
  }

  String _formatTime(int hour, int minute) {
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour:${minute.toString().padLeft(2, '0')} $period';
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();

    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 12,
      tintOpacityStart: 0.08,
      tintOpacityEnd: 0.03,
      borderOpacity: 0.14,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.notifications_active_outlined,
                  color: AppColors.primary, size: 18),
              SizedBox(width: 8),
              Text(
                'Notification Preferences',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ---- Savings milestone ----
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Savings Milestone',
                        style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      _milestoneEnabled
                          ? 'Notify every ₹${_milestoneCtrl.text.isEmpty ? '0' : _milestoneCtrl.text} saved'
                          : 'Get notified as your savings grow',
                      style: const TextStyle(
                          color: AppColors.textSecondary, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _milestoneEnabled,
                activeColor: AppColors.primary,
                onChanged: _onMilestoneToggle,
              ),
            ],
          ),
          if (_milestoneEnabled) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: Radii.smAll,
                border: Border.all(color: AppColors.border),
              ),
              child: TextField(
                controller: _milestoneCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: _onMilestoneAmountChanged,
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
                decoration: const InputDecoration(
                  prefixText: '₹ ',
                  prefixStyle: TextStyle(color: AppColors.textSecondary),
                  hintText: '500',
                  hintStyle: TextStyle(color: AppColors.textHint),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ],

          const SizedBox(height: 16),
          Divider(color: AppColors.divider.withOpacity(0.5), height: 1),
          const SizedBox(height: 16),

          // ---- Recurring reminder ----
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Recurring Reminder',
                        style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      _reminderEnabled
                          ? '${_frequency[0].toUpperCase()}${_frequency.substring(1)} at ${_formatTime(_hour, _minute)}'
                          : 'A regular nudge to check your budget',
                      style: const TextStyle(
                          color: AppColors.textSecondary, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _reminderEnabled,
                activeColor: AppColors.primary,
                onChanged: _onReminderToggle,
              ),
            ],
          ),
          if (_reminderEnabled) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                for (final f in ['daily', 'weekly', 'monthly']) ...[
                  Expanded(child: _FrequencyPill(
                    label: f[0].toUpperCase() + f.substring(1),
                    selected: _frequency == f,
                    onTap: () => _setFrequency(f),
                  )),
                  if (f != 'monthly') const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 12),
            PressableScale(
              onTap: _pickTime,
              child: SizedBox(
                width: double.infinity,
                child: GlassContainer(
                  color: AppColors.gold,
                  secondaryColor: AppColors.primary,
                  borderRadius: Radii.mdAll,
                  blurSigma: 20,
                  tintOpacityStart: 0.20,
                  tintOpacityEnd: 0.05,
                  borderOpacity: 0.24,
                  boxShadow: AppShadows.soft,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: AppColors.gold.withOpacity(0.18),
                          borderRadius: Radii.smAll,
                        ),
                        child: const Icon(Icons.schedule, color: AppColors.gold, size: 16),
                      ),
                      const SizedBox(width: 12),
                      Text(_formatTime(_hour, _minute),
                          style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600)),
                      const Spacer(),
                      const Text('Change',
                          style: TextStyle(
                              color: AppColors.primary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ),
            if (_frequency == 'weekly') ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (int i = 0; i < 7; i++)
                    _WeekdayChip(
                      label: _weekdayLabels[i],
                      selected: _weekday == i + 1,
                      onTap: () => _setWeekday(i + 1),
                    ),
                ],
              ),
            ],
            if (_frequency == 'monthly') ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Day of month:',
                      style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 56,
                    child: TextField(
                      controller: _dayOfMonthCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => _applySchedule(),
                      style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                        filled: true,
                        fillColor: AppColors.surface,
                        border: OutlineInputBorder(
                          borderRadius: Radii.smAll,
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                      ),
                    ),
                  ),
                  const Text(' (1–28)',
                      style: TextStyle(color: AppColors.textHint, fontSize: 11)),
                ],
              ),
            ],
          ],

          const SizedBox(height: 16),
          Divider(color: AppColors.divider.withOpacity(0.5), height: 1),
          const SizedBox(height: 12),
          PressableScale(
            onTap: _checkingRenewals ? null : _checkRenewalsNow,
            child: Row(
              children: [
                const Icon(Icons.autorenew, color: AppColors.textSecondary, size: 16),
                const SizedBox(width: 8),
                Text(
                  _checkingRenewals ? 'Checking...' : 'Check subscription renewals now',
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FrequencyPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FrequencyPill({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.primary.withOpacity(0.18) : AppColors.surface,
          borderRadius: Radii.smAll,
          border: Border.all(color: selected ? AppColors.primary : AppColors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.primary : AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

// A frosted glass bottom sheet wrapping a native-feeling iOS scroll-wheel
// time picker — replaces the stock Material clock dial, which read as a
// generic system dialog next to the rest of the app's custom glass cards.
class _TimePickerSheet extends StatefulWidget {
  final TimeOfDay initial;
  const _TimePickerSheet({required this.initial});

  @override
  State<_TimePickerSheet> createState() => _TimePickerSheetState();
}

class _TimePickerSheetState extends State<_TimePickerSheet> {
  late DateTime _selected;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selected = DateTime(
        now.year, now.month, now.day, widget.initial.hour, widget.initial.minute);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: ClipRRect(
          borderRadius: Radii.xlAll,
          child: BackdropFilter(
            // Heavier blur + a much lighter fill than a normal card so the
            // dashboard behind actually shows through — this is what reads
            // as "glass" rather than a solid panel with a blurred edge.
            filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppColors.elevated.withOpacity(0.55),
                    AppColors.surface.withOpacity(0.45),
                  ],
                ),
                borderRadius: Radii.xlAll,
                // A plain BoxDecoration.border can't paint a gradient, so we
                // approximate the light-catching glass edge with a single
                // soft, semi-transparent highlight color instead.
                border: Border.all(color: Colors.white.withOpacity(0.18), width: 1.2),
                boxShadow: [
                  ...AppShadows.floating,
                  BoxShadow(
                    color: AppColors.gold.withOpacity(0.10),
                    blurRadius: 40,
                    spreadRadius: -8,
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.24),
                        borderRadius: Radii.pillAll,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel',
                            style: TextStyle(
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600)),
                      ),
                      const Spacer(),
                      const Text('Reminder time',
                          style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.bold)),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.pop(
                            context,
                            TimeOfDay(
                                hour: _selected.hour, minute: _selected.minute)),
                        child: const Text('Done',
                            style: TextStyle(
                                color: AppColors.gold,
                                fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  Divider(height: 25, thickness: 1, color: Colors.white.withOpacity(0.08)),
                  SizedBox(
                    height: 200,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Custom highlight in place of iOS's flat grey
                        // selection box — a soft gold/green glass pill that
                        // matches the sheet instead of clashing with it.
                        IgnorePointer(
                          child: Container(
                            height: 40,
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  AppColors.gold.withOpacity(0.22),
                                  AppColors.primary.withOpacity(0.16),
                                ],
                              ),
                              borderRadius: Radii.mdAll,
                              border: Border.all(
                                  color: AppColors.gold.withOpacity(0.45), width: 1),
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.gold.withOpacity(0.20),
                                  blurRadius: 16,
                                  spreadRadius: -2,
                                ),
                              ],
                            ),
                          ),
                        ),
                        CupertinoTheme(
                          data: CupertinoThemeData(
                            brightness: Brightness.dark,
                            primaryColor: AppColors.gold,
                            textTheme: CupertinoTextThemeData(
                              dateTimePickerTextStyle: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 21,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          child: CupertinoDatePicker(
                            mode: CupertinoDatePickerMode.time,
                            initialDateTime: _selected,
                            use24hFormat: false,
                            backgroundColor: Colors.transparent,
                            selectionOverlayBuilder: (
                              BuildContext context, {
                              required int selectedIndex,
                              required int columnCount,
                            }) =>
                                null,
                            onDateTimeChanged: (dt) => setState(() => _selected = dt),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WeekdayChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _WeekdayChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary.withOpacity(0.18) : AppColors.surface,
          borderRadius: Radii.pillAll,
          border: Border.all(color: selected ? AppColors.primary : AppColors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.primary : AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
