import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../constants/app_strings.dart';
import '../constants/app_text.dart';
import '../providers/insights_provider.dart';
import '../widgets/error_widget.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_icon_button.dart';
import '../widgets/shimmer.dart';
import '../widgets/skeleton.dart';

class HealthScoreScreen extends StatelessWidget {
  const HealthScoreScreen({super.key});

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
                          Text('Health', style: AppText.h1),
                          SizedBox(height: 2),
                          Text(
                            'Your financial health score',
                            style: AppText.caption,
                          ),
                        ],
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.refresh_rounded,
                      onTap: () =>
                          context.read<InsightsProvider>().fetchAllInsights(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Consumer<InsightsProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading) {
            return const _HealthSkeleton();
          }
          if (provider.hasError) {
            return AppErrorWidget(
              message: provider.errorMessage ?? AppStrings.error,
              onRetry: () => provider.fetchAllInsights(),
            );
          }
          if (provider.healthScore == null) {
            return const Center(
              child: Text(
                AppStrings.noData,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            );
          }

          if (provider.healthScore!.needsIncome) {
            return RefreshIndicator(
              onRefresh: () async =>
                  context.read<InsightsProvider>().fetchAllInsights(),
              color: AppColors.primary,
              backgroundColor: AppColors.surface,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(20, 40, 20, Spacing.navBarClearance(context)),
                child: _EmptyStateCard(
                  icon: Icons.currency_rupee_rounded,
                  title: 'Income needed',
                  message: provider.healthScore!.message,
                ),
              ),
            );
          }

          if (provider.healthScore!.needsTransactions) {
            return RefreshIndicator(
              onRefresh: () async =>
                  context.read<InsightsProvider>().fetchAllInsights(),
              color: AppColors.primary,
              backgroundColor: AppColors.surface,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(20, 40, 20, Spacing.navBarClearance(context)),
                child: _EmptyStateCard(
                  icon: Icons.receipt_long_outlined,
                  title: 'No transactions yet',
                  message: provider.healthScore!.message,
                ),
              ),
            );
          }

          final health = provider.healthScore!;
          final scoreColor = _scoreColor(health.score);

          return RefreshIndicator(
            onRefresh: () async =>
                context.read<InsightsProvider>().fetchAllInsights(),
            color: AppColors.primary,
            backgroundColor: AppColors.surface,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(20, 12, 20, Spacing.navBarClearance(context)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ============== HERO SCORE ==============
                  _HeroScoreCard(
                    score: health.score,
                    label: health.label,
                    message: health.message,
                    color: scoreColor,
                  ),
                  const SizedBox(height: 24),

                  // ============== BREAKDOWN ==============
                  const _SectionTitle(
                    icon: Icons.donut_small_outlined,
                    title: 'Score Breakdown',
                  ),
                  const SizedBox(height: 12),
                  _BreakdownCard(breakdown: health.breakdown),
                  const SizedBox(height: 24),

                  // ============== TIPS ==============
                  const _SectionTitle(
                    icon: Icons.tips_and_updates_outlined,
                    title: 'Improvement Tips',
                  ),
                  const SizedBox(height: 12),
                  _TipsCard(tips: health.improvementTips),
                  const SizedBox(height: 24),

                  // ============== SUBSCRIPTIONS SUMMARY ==============
                  const _SectionTitle(
                    icon: Icons.autorenew,
                    title: 'Subscriptions',
                  ),
                  const SizedBox(height: 12),
                  _SubscriptionSummaryCard(
                      count: health.subscriptionsFound),
                  const SizedBox(height: 24),

                  // ============== PREVIEW: TREND ==============
                  _SectionTitle(
                    icon: Icons.show_chart,
                    title: 'Score Trend',
                    trailing: _ComingSoonBadge(),
                  ),
                  const SizedBox(height: 12),
                  _TrendPreviewCard(currentScore: health.score),
                  const SizedBox(height: 24),

                  // ============== PREVIEW: MOM COMPARISON ==============
                  _SectionTitle(
                    icon: Icons.compare_arrows,
                    title: 'Month over Month',
                    trailing: _ComingSoonBadge(),
                  ),
                  const SizedBox(height: 12),
                  _MoMPreviewCard(currentScore: health.score),
                ],
              ),
            ),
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

  static Color _scoreColor(double score) {
    // 90+ gets its own gold "elite" tier — distinct from the ordinary
    // green "good" range instead of blending into it.
    if (score >= 90) return AppColors.gold;
    if (score >= 60) return AppColors.primary;
    if (score >= 40) return AppColors.warning;
    return AppColors.error;
  }
}

// ==========================================================
// NEEDS INCOME — shown when the user has no monthly_income set, so we
// don't silently fake a number to compute a misleading score.
// ==========================================================
// Shared empty-state card for the health score screen — used both when
// the user hasn't set an income yet and when they have no transactions
// yet, so neither case falls through to a fully-computed score.
class _EmptyStateCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const _EmptyStateCard({
    required this.icon,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.warning,
      borderRadius: Radii.xlAll,
      blurSigma: 16,
      tintOpacityStart: 0.12,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.18,
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: AppColors.warning.withOpacity(0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: AppColors.warning,
              size: 32,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// SKELETON — shown while the health score is first loading
// ==========================================================
class _HealthSkeleton extends StatelessWidget {
  const _HealthSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(20, 12, 20, Spacing.navBarClearance(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SkeletonCard(
              borderRadius: Radii.xlAll,
              padding: EdgeInsets.symmetric(vertical: 28, horizontal: 20),
              child: Column(
                children: [
                  SkeletonCircle(size: 176),
                  SizedBox(height: 20),
                  SkeletonBox(
                      width: 100, height: 26, borderRadius: Radii.pillAll),
                  SizedBox(height: 12),
                  SkeletonBox(width: 220, height: 13),
                  SizedBox(height: 6),
                  SkeletonBox(width: 160, height: 13),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const SkeletonBox(width: 140, height: 16),
            const SizedBox(height: 12),
            SkeletonCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: List.generate(
                  4,
                  (i) => Padding(
                    padding: EdgeInsets.only(bottom: i < 3 ? 18 : 0),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            SkeletonBox(
                                width: 32, height: 32, borderRadius: Radii.smAll),
                            SizedBox(width: 12),
                            Expanded(
                                child: SkeletonBox(width: 100, height: 14)),
                            SkeletonBox(width: 30, height: 14),
                          ],
                        ),
                        SizedBox(height: 8),
                        SkeletonBox(height: 8, borderRadius: Radii.xsAll),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            const SkeletonBox(width: 160, height: 16),
            const SizedBox(height: 12),
            ...List.generate(
              3,
              (i) => const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: SkeletonCard(
                  padding: EdgeInsets.all(14),
                  child: Row(
                    children: [
                      SkeletonCircle(size: 26),
                      SizedBox(width: 12),
                      Expanded(
                          child: SkeletonBox(width: 160, height: 14)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================================
// SECTION TITLE HELPER
// ==========================================================
class _SectionTitle extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;

  const _SectionTitle({
    required this.icon,
    required this.title,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: AppColors.textSecondary),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _ComingSoonBadge extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.info.withOpacity(0.15),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Text(
        'Coming soon',
        style: TextStyle(
          color: AppColors.info,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

// ==========================================================
// HERO SCORE CARD — animated ring + label + message
// ==========================================================
class _HeroScoreCard extends StatefulWidget {
  final double score;
  final String label;
  final String message;
  final Color color;

  const _HeroScoreCard({
    required this.score,
    required this.label,
    required this.message,
    required this.color,
  });

  @override
  State<_HeroScoreCard> createState() => _HeroScoreCardState();
}

class _HeroScoreCardState extends State<_HeroScoreCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fill;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1400),
      vsync: this,
    );
    _fill = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant _HeroScoreCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.score != widget.score) {
      _controller
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: widget.color,
      borderRadius: Radii.xlAll,
      blurSigma: 20,
      tintOpacityStart: 0.22,
      tintOpacityEnd: 0.08,
      borderOpacity: 0.35,
      boxShadow: AppShadows.coloredGlow(widget.color, opacity: 0.14),
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      child: Column(
        children: [
          SizedBox(
            width: 200,
            height: 200,
            child: AnimatedBuilder(
              animation: _fill,
              builder: (context, _) {
                final progress = (widget.score / 100).clamp(0.0, 1.0);
                final currentFill = progress * _fill.value;
                final displayScore = widget.score * _fill.value;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    // Solid backing plate — keeps the ring crisp
                    // regardless of how much the glass blur washes
                    // out behind it.
                    Container(
                      width: 176,
                      height: 176,
                      decoration: const BoxDecoration(
                        color: AppColors.surface,
                        shape: BoxShape.circle,
                      ),
                    ),
                    // Track + progress ring
                    SizedBox.expand(
                      child: CustomPaint(
                        painter: _RingPainter(
                          progress: currentFill,
                          color: widget.color,
                          trackColor: AppColors.divider,
                          strokeWidth: 14,
                        ),
                      ),
                    ),
                    // Center content
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          displayScore.toStringAsFixed(0),
                          style: TextStyle(
                            fontSize: 56,
                            fontWeight: FontWeight.w800,
                            color: widget.color,
                            height: 1,
                            letterSpacing: -1.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'out of 100',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 20),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: widget.color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                color: widget.color,
                fontWeight: FontWeight.w700,
                fontSize: 13,
                letterSpacing: 0.3,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            widget.message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  _RingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    // Track
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    // Progress
    if (progress > 0) {
      final progressPaint = Paint()
        ..shader = SweepGradient(
          startAngle: -math.pi / 2,
          endAngle: math.pi * 3 / 2,
          colors: [color.withOpacity(0.6), color],
        ).createShader(Rect.fromCircle(center: center, radius: radius))
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.trackColor != trackColor;
}

// ==========================================================
// BREAKDOWN CARD — animated horizontal bars
// ==========================================================
class _BreakdownCard extends StatelessWidget {
  final Map<String, dynamic> breakdown;

  const _BreakdownCard({required this.breakdown});

  @override
  Widget build(BuildContext context) {
    final entries = breakdown.entries.toList();
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 14,
      tintOpacityStart: 0.14,
      tintOpacityEnd: 0.05,
      borderOpacity: 0.25,
      boxShadow: AppShadows.soft,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < entries.length; i++) ...[
            _BreakdownRow(
              label: _formatKey(entries[i].key),
              value: (entries[i].value as num).toDouble(),
              icon: _iconFor(entries[i].key),
              delayMs: i * 120,
            ),
            if (i < entries.length - 1) const SizedBox(height: 18),
          ],
        ],
      ),
    );
  }

  static String _formatKey(String key) {
    return key
        .replaceAll('_', ' ')
        .split(' ')
        .map((w) =>
            w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '')
        .join(' ');
  }

  static IconData _iconFor(String key) {
    switch (key.toLowerCase()) {
      case 'savings_ratio':
      case 'savings':
        return Icons.savings_outlined;
      case 'subscription_score':
      case 'subscriptions':
        return Icons.autorenew;
      case 'anomaly_score':
      case 'anomalies':
        return Icons.warning_amber_rounded;
      case 'consistency_score':
      case 'consistency':
        return Icons.timeline;
      case 'budget_score':
      case 'budget':
        return Icons.account_balance_wallet_outlined;
      default:
        return Icons.analytics_outlined;
    }
  }
}

class _BreakdownRow extends StatefulWidget {
  final String label;
  final double value;
  final IconData icon;
  final int delayMs;

  const _BreakdownRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.delayMs,
  });

  @override
  State<_BreakdownRow> createState() => _BreakdownRowState();
}

class _BreakdownRowState extends State<_BreakdownRow>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 900),
      vsync: this,
    );
    _anim = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    Future.delayed(Duration(milliseconds: widget.delayMs), () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color get _color {
    if (widget.value >= 70) return AppColors.success;
    if (widget.value >= 40) return AppColors.warning;
    return AppColors.error;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final t = _anim.value;
        final progress = (widget.value / 100).clamp(0.0, 1.0) * t;
        final displayValue = widget.value * t;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: _color.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child:
                      Icon(widget.icon, size: 18, color: _color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.label,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${displayValue.toStringAsFixed(0)}%',
                  style: TextStyle(
                    color: _color,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                backgroundColor: AppColors.divider.withOpacity(0.4),
                valueColor: AlwaysStoppedAnimation<Color>(_color),
              ),
            ),
          ],
        );
      },
    );
  }
}

// ==========================================================
// TIPS CARD — rounded pill-style list
// ==========================================================
class _TipsCard extends StatelessWidget {
  final List<String> tips;

  const _TipsCard({required this.tips});

  @override
  Widget build(BuildContext context) {
    if (tips.isEmpty) {
      return const GlassContainer(
        color: AppColors.primary,
        borderRadius: Radii.lgAll,
        blurSigma: 8,
        tintOpacityStart: 0.06,
        tintOpacityEnd: 0.02,
        borderOpacity: 0.10,
        padding: EdgeInsets.all(20),
        child: Center(
          child: Text(
            'No tips available.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    return Column(
      children: [
        for (int i = 0; i < tips.length; i++) ...[
          _TipRow(tip: tips[i], index: i + 1),
          if (i < tips.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _TipRow extends StatelessWidget {
  final String tip;
  final int index;

  const _TipRow({required this.tip, required this.index});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.mdAll,
      blurSigma: 8,
      tintOpacityStart: 0.06,
      tintOpacityEnd: 0.02,
      borderOpacity: 0.14,
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: AppColors.primary.withOpacity(0.15),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                '$index',
                style: const TextStyle(
                  color: AppColors.primary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              tip,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// SUBSCRIPTION SUMMARY CARD
// ==========================================================
class _SubscriptionSummaryCard extends StatelessWidget {
  final int count;

  const _SubscriptionSummaryCard({required this.count});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.warning,
      borderRadius: Radii.lgAll,
      blurSigma: 16,
      tintOpacityStart: 0.12,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.16,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.warning.withOpacity(0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.autorenew,
              color: AppColors.warning,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Active Subscriptions',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Recurring monthly commitments',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.warning.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count',
              style: const TextStyle(
                color: AppColors.warning,
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================================
// TREND PREVIEW CARD — placeholder chart shape, "coming soon"
// ==========================================================
class _TrendPreviewCard extends StatelessWidget {
  final double currentScore;

  const _TrendPreviewCard({required this.currentScore});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 12,
      tintOpacityStart: 0.08,
      tintOpacityEnd: 0.03,
      borderOpacity: 0.12,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Your score over time',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Coming when you have more history',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 110,
            child: CustomPaint(
              size: Size.infinite,
              painter: _FakeTrendPainter(currentScore: currentScore),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(6, (i) {
              const months = ['Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul'];
              return Text(
                months[i],
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 10,
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _FakeTrendPainter extends CustomPainter {
  final double currentScore;

  _FakeTrendPainter({required this.currentScore});

  @override
  void paint(Canvas canvas, Size size) {
    // Gently rising fake series ending at currentScore
    final points = <Offset>[];
    final base = (currentScore * 0.7).clamp(20.0, 90.0);
    final variance = [0.0, 4.0, -2.0, 6.0, 3.0, 0.0];
    for (int i = 0; i < 6; i++) {
      final progress = i / 5;
      final target = base + (currentScore - base) * progress + variance[i];
      final x = size.width * (i / 5);
      final y = size.height - (target / 100 * size.height);
      points.add(Offset(x, y.clamp(4.0, size.height - 4.0)));
    }

    // Filled area under the line
    final areaPath = Path()..moveTo(points.first.dx, size.height);
    for (final p in points) {
      areaPath.lineTo(p.dx, p.dy);
    }
    areaPath.lineTo(points.last.dx, size.height);
    areaPath.close();

    final areaPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          AppColors.primary.withOpacity(0.28),
          AppColors.primary.withOpacity(0.0),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawPath(areaPath, areaPaint);

    // Line
    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      linePath.lineTo(p.dx, p.dy);
    }
    final linePaint = Paint()
      ..color = AppColors.primary.withOpacity(0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, linePaint);

    // Dashed vertical guide for latest point (marks "current")
    final dashPaint = Paint()
      ..color = AppColors.textSecondary.withOpacity(0.35)
      ..strokeWidth = 1;
    _drawDashedLine(
      canvas,
      Offset(points.last.dx, 0),
      Offset(points.last.dx, size.height),
      dashPaint,
    );

    // Point dot at end
    final dotPaint = Paint()..color = AppColors.primary;
    canvas.drawCircle(points.last, 5, dotPaint);
    canvas.drawCircle(
      points.last,
      5,
      Paint()
        ..color = AppColors.background
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  void _drawDashedLine(
      Canvas canvas, Offset start, Offset end, Paint paint) {
    const dashHeight = 3.0;
    const dashSpace = 3.0;
    double y = start.dy;
    while (y < end.dy) {
      canvas.drawLine(Offset(start.dx, y), Offset(start.dx, y + dashHeight),
          paint);
      y += dashHeight + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant _FakeTrendPainter old) =>
      old.currentScore != currentScore;
}

// ==========================================================
// MOM PREVIEW CARD — placeholder comparison
// ==========================================================
class _MoMPreviewCard extends StatelessWidget {
  final double currentScore;

  const _MoMPreviewCard({required this.currentScore});

  @override
  Widget build(BuildContext context) {
    final previewPrevious = (currentScore * 0.85).clamp(0, 100).toDouble();
    return GlassContainer(
      color: AppColors.primary,
      borderRadius: Radii.lgAll,
      blurSigma: 12,
      tintOpacityStart: 0.08,
      tintOpacityEnd: 0.03,
      borderOpacity: 0.12,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: _MoMSide(
              label: 'Last month',
              value: previewPrevious,
              faded: true,
            ),
          ),
          const SizedBox(width: 16),
          Column(
            children: [
              Icon(
                Icons.arrow_forward,
                size: 22,
                color: AppColors.textSecondary.withOpacity(0.6),
              ),
              const SizedBox(height: 4),
              Text(
                'Preview',
                style: TextStyle(
                  color: AppColors.textSecondary.withOpacity(0.7),
                  fontSize: 10,
                ),
              ),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _MoMSide(
              label: 'This month',
              value: currentScore,
              faded: false,
            ),
          ),
        ],
      ),
    );
  }
}

class _MoMSide extends StatelessWidget {
  final String label;
  final double value;
  final bool faded;

  const _MoMSide({
    required this.label,
    required this.value,
    required this.faded,
  });

  @override
  Widget build(BuildContext context) {
    final color = faded
        ? AppColors.textSecondary
        : (value >= 80
            ? AppColors.success
            : value >= 60
                ? AppColors.primary
                : value >= 40
                    ? AppColors.warning
                    : AppColors.error);
    return Column(
      children: [
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          value.toStringAsFixed(0),
          style: TextStyle(
            color: color,
            fontSize: 28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
      ],
    );
  }
}
