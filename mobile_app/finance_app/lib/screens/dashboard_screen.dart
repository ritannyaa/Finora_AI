import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_strings.dart';
import '../constants/app_text.dart';
import '../models/health_score_model.dart';
import '../models/monthly_summary_model.dart';
import '../models/savings_model.dart';
import '../providers/auth_provider.dart';
import '../providers/insights_provider.dart';
import '../providers/intelligence_provider.dart';
import '../providers/savings_provider.dart';
import '../providers/transaction_provider.dart';
import '../utils/merchant_icon.dart';
import '../widgets/animated_number.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/error_widget.dart';
import '../widgets/glass_container.dart';
import '../widgets/intelligence_widgets.dart';
import '../widgets/profile_sheet.dart';
import '../widgets/shimmer.dart';
import '../widgets/skeleton.dart';
import 'chat_screen.dart';
import 'intelligence/alerts_screen.dart';
import 'intelligence/cash_flow_forecast_screen.dart';
import 'intelligence/intelligence_hub_screen.dart';
import 'receipt_scanner_screen.dart';
import '../widgets/finora_ai_icon.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: Consumer3<TransactionProvider, InsightsProvider,
            SavingsProvider>(
          builder: (context, txProvider, insightsProvider, savingsProvider, _) {
            if (txProvider.isLoading) return const _DashboardSkeleton();
            if (txProvider.hasError) {
              return AppErrorWidget(
                message: txProvider.errorMessage ?? AppStrings.error,
                onRetry: () => txProvider.refresh(),
              );
            }

            return RefreshIndicator(
              onRefresh: () async {
                await txProvider.refresh();
                await insightsProvider.fetchAllInsights();
                await savingsProvider.fetchAll();
                if (context.mounted) {
                  await context.read<IntelligenceProvider>().fetchSummary();
                }
              },
              color: AppColors.primary,
              backgroundColor: AppColors.surface,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  // ============ TOP BAR ============
                  SliverToBoxAdapter(
                    child: _TopBar(
                      onScan: () => Navigator.of(context).push(
                        AppRoute(
                          builder: (_) => const ReceiptScannerScreen(),
                        ),
                      ),
                    ),
                  ),

                  // ============ HERO WELCOME ============
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                          Spacing.lg, Spacing.sm, Spacing.lg, Spacing.lg),
                      child: _HeroWelcome(),
                    ),
                  ),

                  // ============ SPENT THIS MONTH HERO CARD ============
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: Spacing.pageHorizontal,
                      child: _SpendHeroCard(summary: txProvider.monthlySummary),
                    ),
                  ),

                  Spacing.vMd.asSliver,

                  // ============ HEALTH / SAVINGS GRID ============
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: Spacing.pageHorizontal,
                      child: _StatGrid(
                        healthScore: insightsProvider.healthScore,
                        savingsSummary: savingsProvider.summary,
                      ),
                    ),
                  ),

                  Spacing.vMd.asSliver,

                  // ============ PROACTIVE INSIGHT / OUTLOOK ============
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: Spacing.pageHorizontal,
                      child: Consumer<IntelligenceProvider>(
                        builder: (context, intel, _) {
                          final top = intel.topInsight;
                          return Column(
                            children: [
                              _InsightBanner(
                                message: top?.text ?? insightsProvider.healthScore?.message,
                                aiWorded: top?.isAiWorded ?? false,
                                onTap: top == null
                                    ? null
                                    : () => Navigator.of(context).push(
                                          AppRoute(builder: (_) => const IntelligenceHubScreen()),
                                        ),
                              ),
                              if (intel.outlookMessage != null &&
                                  intel.outlookMessage!.isNotEmpty) ...[
                                Spacing.vMd,
                                _OutlookCard(
                                  message: intel.outlookMessage!,
                                  status: intel.outlookStatus,
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                  ),

                  Spacing.vXl.asSliver,

                  // ============ QUICK ACTIONS ============
                  const SliverToBoxAdapter(child: _QuickActionsRow()),

                  Spacing.vXl.asSliver,

                  // ============ RECENT ACTIVITY ============
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: Spacing.pageHorizontal,
                      child: _RecentActivitySection(
                        transactions: txProvider.transactions.take(5).toList(),
                      ),
                    ),
                  ),

                  // Bottom breathing room — just enough to clear the
                  // floating nav bar so the last card can scroll fully
                  // into view; everything above it passes naturally
                  // behind the bar's frosted glass while scrolling.
                  SliverToBoxAdapter(
                    child: SizedBox(height: Spacing.navBarClearance(context)),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ==========================================================
// SKELETON — shown while the dashboard's first load is in flight
// ==========================================================
class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            Spacing.lg, Spacing.xxl, Spacing.lg, Spacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SkeletonBox(width: 90, height: 13),
            Spacing.vSm,
            const SkeletonBox(width: 160, height: 28),
            Spacing.vSm,
            const SkeletonBox(width: 220, height: 14),
            Spacing.vXl,
            SkeletonCard(
              borderRadius: Radii.xlAll,
              padding: const EdgeInsets.all(Spacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkeletonBox(width: 120, height: 11),
                  Spacing.vMd,
                  const SkeletonBox(width: 160, height: 42),
                  Spacing.vLg,
                  Container(height: 1, color: AppColors.divider),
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
            Spacing.vMd,
            const Row(
              children: [
                Expanded(child: SkeletonCard(height: 118)),
                Spacing.hMd,
                Expanded(child: SkeletonCard(height: 118)),
              ],
            ),
            Spacing.vMd,
            const SkeletonCard(height: 56),
            Spacing.vXl,
            const SkeletonBox(width: 110, height: 16),
            Spacing.vMd,
            const Row(
              children: [
                Expanded(child: SkeletonCard(height: 110)),
                Spacing.hMd,
                Expanded(child: SkeletonCard(height: 110)),
              ],
            ),
            Spacing.vXl,
            const SkeletonBox(width: 140, height: 16),
            Spacing.vMd,
            SkeletonCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: List.generate(
                  4,
                  (i) => const Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: Spacing.md, vertical: Spacing.md),
                    child: Row(
                      children: [
                        SkeletonCircle(size: 44),
                        Spacing.hMd,
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonBox(width: 120, height: 13),
                              Spacing.vXs,
                              SkeletonBox(width: 80, height: 11),
                            ],
                          ),
                        ),
                        Spacing.hSm,
                        SkeletonBox(width: 46, height: 14),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statBone() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SkeletonBox(width: 40, height: 11),
        Spacing.vXs,
        SkeletonBox(width: 56, height: 15),
      ],
    );
  }
}

// ==========================================================
// TOP BAR — Custom, replaces AppBar for more control
// ==========================================================
class _TopBar extends StatelessWidget {
  final VoidCallback onScan;

  const _TopBar({required this.onScan});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          Spacing.lg, Spacing.lg, Spacing.lg, Spacing.sm),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            Text(
              AppStrings.appName.toUpperCase(),
              style: AppText.label.copyWith(
                color: AppColors.textSecondary,
                fontSize: 12,
                letterSpacing: 1.6,
              ),
            ),
            const Spacer(),
            CountBadge(
              count: context.select<IntelligenceProvider, int>(
                  (p) => p.unreadCount),
              child: _CircleIconAction(
                icon: Icons.notifications_none_rounded,
                onTap: () => Navigator.of(context).push(
                  AppRoute(builder: (_) => const AlertsScreen()),
                ),
                tint: AppColors.textPrimary,
              ),
            ),
            Spacing.hSm,
            _CircleIconAction(
              icon: Icons.cloud_upload_outlined,
              onTap: onScan,
              tint: AppColors.textPrimary,
            ),
            Spacing.hSm,
            const _ProfileAvatar(),
          ],
        ),
      ),
    );
  }
}

class _CircleIconAction extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color tint;

  const _CircleIconAction({
    required this.icon,
    required this.onTap,
    required this.tint,
  });

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      child: GlassContainer(
        circle: true,
        color: AppColors.primary,
        tintOpacityStart: 0.16,
        tintOpacityEnd: 0.05,
        blurSigma: 12,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 18, color: tint),
        ),
      ),
    );
  }
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar();

  @override
  Widget build(BuildContext context) {
    return Consumer<AuthProvider>(
      builder: (context, auth, _) {
        final initial = auth.user?.displayName.isNotEmpty == true
            ? auth.user!.displayName[0].toUpperCase()
            : '?';
        return PressableScale(
          onTap: () => ProfileSheet.show(context),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              shape: BoxShape.circle,
              boxShadow: AppShadows.coloredGlow(AppColors.primary,
                  opacity: 0.35),
            ),
            child: Center(
              child: Text(
                initial,
                style: AppText.bodyOn(AppColors.textOnPrimary).copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ==========================================================
// HERO WELCOME
// ==========================================================
class _HeroWelcome extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Consumer<AuthProvider>(
      builder: (context, auth, _) {
        final name = auth.user?.displayName ?? 'there';
        final hour = DateTime.now().hour;
        final greeting = hour < 12
            ? 'Good morning'
            : hour < 17
                ? 'Good afternoon'
                : 'Good evening';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              greeting,
              style: AppText.captionOn(AppColors.textSecondary).copyWith(
                fontSize: 13,
                letterSpacing: 0.2,
              ),
            ),
            Spacing.vXs,
            Text(name, style: AppText.h1),
            Spacing.vSm,
            Text(
              "Here's your money, quietly working.",
              style: AppText.body.copyWith(
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        );
      },
    );
  }
}

// ==========================================================
// SPENT THIS MONTH — hero card
// ==========================================================
class _SpendHeroCard extends StatelessWidget {
  final MonthlySummaryModel? summary;

  const _SpendHeroCard({required this.summary});

  @override
  Widget build(BuildContext context) {
    final total = summary?.totalSpent ?? 0;
    final daily = summary?.dailyAverage;
    final count = summary?.transactionCount;
    final topName = summary?.topMerchant?.name;

    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.xlAll,
      blurSigma: 22,
      tintOpacityStart: 0.16,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.16,
      boxShadow: AppShadows.coloredGlow(AppColors.primary, opacity: 0.10),
      padding: const EdgeInsets.all(Spacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('SPENT THIS MONTH', style: AppText.label),
          Spacing.vMd,
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: total),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (context, animatedTotal, _) {
              final parts = animatedTotal.toStringAsFixed(2).split('.');
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8, right: 2),
                    child: Text(
                      '₹',
                      style: AppText.title
                          .copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                  Text(
                    parts[0],
                    style: AppText.display.copyWith(fontSize: 46),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Text(
                      '.${parts.length > 1 ? parts[1] : '00'}',
                      style: AppText.h2.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 20,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          Spacing.vLg,
          const Divider(color: AppColors.divider, height: 1),
          Spacing.vLg,
          Row(
            children: [
              _SpendStat(
                label: 'Daily',
                valueWidget: daily != null
                    ? AnimatedNumber(
                        value: daily,
                        formatter: (v) => '₹${v.toStringAsFixed(2)}',
                        style: AppText.title,
                      )
                    : null,
                value: '—',
              ),
              _SpendStat(
                label: 'Transactions',
                valueWidget: count != null
                    ? AnimatedNumber(
                        value: count.toDouble(),
                        formatter: (v) => v.toStringAsFixed(0),
                        style: AppText.title,
                      )
                    : null,
                value: '—',
              ),
              _SpendStat(
                label: 'Top',
                value: topName ?? '—',
                valueColor: AppColors.gold,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SpendStat extends StatelessWidget {
  final String label;
  final String value;
  final Widget? valueWidget;
  final Color? valueColor;

  const _SpendStat({
    required this.label,
    required this.value,
    this.valueWidget,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.caption),
          Spacing.vXs,
          valueWidget ??
              Text(
                value,
                style: AppText.title
                    .copyWith(color: valueColor ?? AppColors.textPrimary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        ],
      ),
    );
  }
}

// ==========================================================
// HEALTH / SAVINGS — 2-card grid
// ==========================================================
class _StatGrid extends StatelessWidget {
  final HealthScoreModel? healthScore;
  final SavingsSummary? savingsSummary;

  const _StatGrid({required this.healthScore, required this.savingsSummary});

  @override
  Widget build(BuildContext context) {
    final goal = savingsSummary?.goal;
    return Row(
      children: [
        Expanded(
          child: _StatCard(
            icon: Icons.favorite_rounded,
            label: 'HEALTH',
            value: healthScore != null
                ? healthScore!.score.toStringAsFixed(0)
                : '—',
            numericValue: healthScore?.score,
            trailing: healthScore != null ? '/100' : null,
            valueColor: AppColors.primary,
            caption: healthScore?.label ?? 'No data yet',
          ),
        ),
        Spacing.hMd,
        Expanded(
          child: _StatCard(
            icon: Icons.savings_rounded,
            label: 'SAVINGS',
            value: goal != null ? goal.progressPercent.toStringAsFixed(0) : '—',
            numericValue: goal?.progressPercent,
            trailing: goal != null ? '%' : null,
            valueColor: AppColors.gold,
            accentColor: AppColors.gold,
            caption: goal != null ? '${goal.name} goal' : 'No goal set',
          ),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final double? numericValue;
  final String? trailing;
  final Color valueColor;
  final Color accentColor;
  final String caption;

  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.valueColor,
    required this.caption,
    this.accentColor = AppColors.primary,
    this.numericValue,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: accentColor,
      borderRadius: Radii.lgAll,
      blurSigma: 14,
      tintOpacityStart: 0.10,
      tintOpacityEnd: 0.03,
      borderOpacity: 0.12,
      padding: const EdgeInsets.all(Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.15),
                  borderRadius: Radii.smAll,
                ),
                child: Icon(icon, size: 16, color: accentColor),
              ),
              const Spacer(),
              Text(label, style: AppText.label.copyWith(fontSize: 10)),
            ],
          ),
          Spacing.vMd,
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              numericValue != null
                  ? AnimatedNumber(
                      value: numericValue!,
                      formatter: (v) => v.toStringAsFixed(0),
                      style: AppText.h1
                          .copyWith(color: valueColor, fontSize: 32),
                    )
                  : Text(
                      value,
                      style:
                          AppText.h1.copyWith(color: valueColor, fontSize: 32),
                    ),
              if (trailing != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5, left: 2),
                  child: Text(
                    trailing!,
                    style: AppText.caption.copyWith(fontSize: 14),
                  ),
                ),
            ],
          ),
          Spacing.vXs,
          Text(
            caption,
            style: AppText.caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// PACE INSIGHT BANNER
// ==========================================================
class _InsightBanner extends StatelessWidget {
  final String? message;
  final bool aiWorded;
  final VoidCallback? onTap;

  const _InsightBanner({required this.message, this.aiWorded = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    if (message == null || message!.isEmpty) return const SizedBox.shrink();
    final banner = GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 16,
      tintOpacityStart: 0.14,
      tintOpacityEnd: 0.05,
      borderOpacity: 0.2,
      padding: const EdgeInsets.all(Spacing.md),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.bolt_rounded,
              color: AppColors.textOnPrimary,
              size: 18,
            ),
          ),
          Spacing.hMd,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message!,
                  style: AppText.body.copyWith(fontWeight: FontWeight.w600),
                ),
                if (aiWorded) ...[
                  Spacing.vXs,
                  const ProvenanceChip(Provenance.ai),
                ],
              ],
            ),
          ),
          if (onTap != null)
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.textSecondary),
        ],
      ),
    );
    return onTap == null ? banner : PressableScale(onTap: onTap!, child: banner);
  }
}

/// One-line cash-flow outlook. Always a prediction, so it is labelled.
class _OutlookCard extends StatelessWidget {
  final String message;
  final String? status;

  const _OutlookCard({required this.message, this.status});

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'shortage' => AppColors.error,
      'below_buffer' || 'at_risk' => AppColors.warning,
      'ok' => AppColors.primary,
      _ => AppColors.info,
    };
    return PressableScale(
      onTap: () => Navigator.of(context).push(
        AppRoute(builder: (_) => const CashFlowForecastScreen()),
      ),
      child: GlassContainer(
        color: color,
        borderRadius: Radii.lgAll,
        blurSigma: 16,
        tintOpacityStart: 0.12,
        tintOpacityEnd: 0.04,
        borderOpacity: 0.18,
        padding: const EdgeInsets.all(Spacing.md),
        child: Row(
          children: [
            Icon(
              status == 'shortage' || status == 'below_buffer'
                  ? Icons.warning_amber_rounded
                  : Icons.timeline_rounded,
              color: color,
              size: 22,
            ),
            Spacing.hMd,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ProvenanceChip(Provenance.forecast, label: 'Cash-flow forecast'),
                  Spacing.vXs,
                  Text(message, style: AppText.caption.copyWith(color: AppColors.textPrimary)),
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

// ==========================================================
// QUICK ACTIONS — horizontal row of tappable action tiles
// ==========================================================
class _QuickActionsRow extends StatelessWidget {
  const _QuickActionsRow();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: Spacing.pageHorizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Text('Quick Actions', style: AppText.title),
              Spacer(),
              Text(
                'Tap to launch',
                style: AppText.caption,
              ),
            ],
          ),
          Spacing.vMd,
          Row(
            children: [
              Expanded(
                child: _ActionTile(
                  label: 'Scan\nReceipt',
                  icon: Icons.camera_alt_outlined,
                  color: AppColors.primary,
                  onTap: () => Navigator.of(context).push(
                    AppRoute(
                      builder: (_) => const ReceiptScannerScreen(),
                    ),
                  ),
                ),
              ),
              Spacing.hMd,
              Expanded(
                child: _ActionTile(
                  label: 'Ask\nAssistant',
                  iconWidget: const FinoraAiIcon(),
                  color: AppColors.primaryLight,
                  onTap: () => Navigator.of(context).push(
                    AppRoute(
                      builder: (_) => const ChatScreen(),
                      fullscreenDialog: true,
                    ),
                  ),
                ),
              ),
              Spacing.hMd,
              Expanded(
                child: _ActionTile(
                  label: 'Finora\nIntelligence',
                  icon: Icons.insights_rounded,
                  color: AppColors.info,
                  onTap: () => Navigator.of(context).push(
                    AppRoute(
                      builder: (_) => const IntelligenceHubScreen(),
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

class _ActionTile extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Widget? iconWidget;
  final Color color;
  final VoidCallback onTap;

  const _ActionTile({
    required this.label,
    this.icon,
    this.iconWidget,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      child: GlassContainer(
        color: color,
        borderRadius: Radii.lgAll,
        blurSigma: 18,
        tintOpacityStart: 0.32,
        tintOpacityEnd: 0.10,
        borderOpacity: 0.16,
        boxShadow: AppShadows.coloredGlow(color, opacity: 0.12),
        padding: const EdgeInsets.all(Spacing.md),
        child: SizedBox(
          height: 110,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.14),
                  borderRadius: Radii.smAll,
                ),
                child: IconTheme(
                  data: const IconThemeData(color: Colors.white, size: 20),
                  child: iconWidget ?? Icon(icon),
                ),
              ),
              Text(
                label,
                style: AppText.body.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  height: 1.2,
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
// RECENT ACTIVITY
// ==========================================================
class _RecentActivitySection extends StatelessWidget {
  final List transactions;

  const _RecentActivitySection({required this.transactions});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('Recent activity', style: AppText.title),
            const Spacer(),
            PressableScale(
              onTap: () {
                AppSnackBar.info(context, 'Tap the Transactions tab to see all activity');
              },
              child: Text(
                'See all',
                style: AppText.captionOn(AppColors.primary).copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        Spacing.vMd,
        if (transactions.isEmpty)
          const GlassContainer(
            color: AppColors.primary,
            borderRadius: Radii.lgAll,
            blurSigma: 8,
            tintOpacityStart: 0.06,
            tintOpacityEnd: 0.02,
            borderOpacity: 0.10,
            padding: EdgeInsets.all(Spacing.xl),
            child: Center(
              child: Text(
                AppStrings.noTransactions,
                style: AppText.caption,
              ),
            ),
          )
        else
          GlassContainer(
            color: AppColors.primary,
            borderRadius: Radii.lgAll,
            blurSigma: 8,
            tintOpacityStart: 0.06,
            tintOpacityEnd: 0.02,
            borderOpacity: 0.10,
            boxShadow: AppShadows.soft,
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: transactions.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                color: AppColors.divider.withOpacity(0.5),
                indent: 68,
              ),
              itemBuilder: (context, index) {
                final t = transactions[index];
                return _ActivityTile(transaction: t);
              },
            ),
          ),
      ],
    );
  }
}

class _ActivityTile extends StatelessWidget {
  final dynamic transaction;

  const _ActivityTile({required this.transaction});

  @override
  Widget build(BuildContext context) {
    final amount = transaction.formattedAmount as String;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: Spacing.md, vertical: Spacing.md),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.primary.withOpacity(0.12),
              borderRadius: Radii.mdAll,
            ),
            child: Icon(
              merchantIcon(transaction.displayName.toString()),
              color: AppColors.primary,
              size: 20,
            ),
          ),
          Spacing.hMd,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  transaction.displayName,
                  style: AppText.body.copyWith(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Spacing.vXs,
                Text(
                  '${transaction.source.toString().toUpperCase()} · ${transaction.relativeDate}',
                  style: AppText.caption.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
          Spacing.hSm,
          Text(
            amount.isNotEmpty ? amount : '—',
            style: AppText.title.copyWith(
              fontSize: 15,
              color: transaction.isCredit == true ? AppColors.success : null,
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// SLIVER HELPER — for using our fixed SizedBoxes inside slivers
// ==========================================================
extension _SliverGap on Widget {
  Widget get asSliver => SliverToBoxAdapter(child: this);
}
