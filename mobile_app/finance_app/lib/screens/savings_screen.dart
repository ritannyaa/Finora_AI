import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text.dart';
import '../providers/savings_provider.dart';
import '../models/savings_model.dart';
import '../widgets/animated_number.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_icon_button.dart';
import '../widgets/shimmer.dart';
import '../widgets/skeleton.dart';
import 'savings_setup_screen.dart';

class SavingsScreen extends StatefulWidget {
  const SavingsScreen({super.key});

  @override
  State<SavingsScreen> createState() => _SavingsScreenState();
}

class _SavingsScreenState extends State<SavingsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<SavingsProvider>().fetchAll();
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
                          Text('Savings', style: AppText.h1),
                          SizedBox(height: 2),
                          Text(
                            'Round-up goals & progress',
                            style: AppText.caption,
                          ),
                        ],
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.refresh_rounded,
                      onTap: () => context.read<SavingsProvider>().fetchAll(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Consumer<SavingsProvider>(
                  builder: (context, provider, _) {
                    if (provider.isLoading) {
                      return const _SavingsSkeleton();
                    }

                    if (!provider.hasGoal) {
                      return _EmptyState();
                    }

                    return _SavingsDashboard(
                      summary: provider.summary!,
                      history: provider.history,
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

class _EditGoalButton extends StatelessWidget {
  final SavingsGoal goal;

  const _EditGoalButton({required this.goal});

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () => Navigator.push(
        context,
        AppRoute(builder: (_) => const SavingsSetupScreen()),
      ),
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.15),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.edit_rounded, color: Colors.white, size: 18),
      ),
    );
  }
}

class _SavingsSkeleton extends StatelessWidget {
  const _SavingsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 16, 16, Spacing.navBarClearance(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SkeletonCard(
              borderRadius: Radii.xlAll,
              padding: EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonCircle(size: 40),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SkeletonBox(width: 80, height: 11),
                            SizedBox(height: 6),
                            SkeletonBox(width: 140, height: 20),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 20),
                  SkeletonBox(width: 180, height: 38),
                  SizedBox(height: 16),
                  SkeletonBox(height: 12, borderRadius: Radii.smAll),
                  SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      SkeletonBox(width: 110, height: 14),
                      SkeletonBox(width: 90, height: 14),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const SkeletonBox(width: 90, height: 18),
            const SizedBox(height: 12),
            const Row(
              children: [
                Expanded(child: SkeletonCard(height: 90)),
                SizedBox(width: 12),
                Expanded(child: SkeletonCard(height: 90)),
              ],
            ),
            const SizedBox(height: 24),
            const SkeletonBox(width: 140, height: 18),
            const SizedBox(height: 12),
            SkeletonCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: List.generate(
                  4,
                  (i) => const Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: 14, vertical: 14),
                    child: Row(
                      children: [
                        SkeletonCircle(size: 24),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonBox(width: 120, height: 13),
                              SizedBox(height: 6),
                              SkeletonBox(width: 90, height: 11),
                            ],
                          ),
                        ),
                        SkeletonBox(width: 40, height: 20),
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
}

class _EmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: GlassContainer(
        color: AppColors.primary,
        borderRadius: Radii.xlAll,
        blurSigma: 16,
        tintOpacityStart: 0.10,
        tintOpacityEnd: 0.03,
        borderOpacity: 0.14,
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withOpacity(0.3),
                    blurRadius: 32,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: const Icon(
                Icons.savings,
                color: AppColors.textOnPrimary,
                size: 64,
              ),
            ),
            const SizedBox(height: 32),
            const Text(
              'Start Saving',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Round up your purchases and track the savings here. When you\'re ready, transfer the total to your real savings account with one tap.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 15,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 32),
            const _FeatureRow(
              icon: Icons.flag_outlined,
              title: 'Set a goal',
              subtitle: 'iPhone, trip, or emergency fund',
            ),
            const SizedBox(height: 12),
            const _FeatureRow(
              icon: Icons.bolt,
              title: 'Auto round-up',
              subtitle: '₹347 → ₹350 automatically',
            ),
            const SizedBox(height: 12),
            const _FeatureRow(
              icon: Icons.savings,
              title: 'Watch it grow',
              subtitle: 'Small change adds up fast',
            ),
            const SizedBox(height: 40),
            Container(
              width: double.infinity,
              height: 56,
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withOpacity(0.35),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.push(
                    context,
                    AppRoute(
                      builder: (_) => const SavingsSetupScreen(),
                    ),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.add_rounded,
                        color: AppColors.textOnPrimary,
                        size: 22,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Create Your First Goal',
                        style: TextStyle(
                          color: AppColors.textOnPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.2,
                        ),
                      ),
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

class _FeatureRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 32, color: AppColors.primary),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SavingsDashboard extends StatelessWidget {
  final SavingsSummary summary;
  final List<RoundUp> history;

  const _SavingsDashboard({required this.summary, required this.history});

  @override
  Widget build(BuildContext context) {
    final goal = summary.goal!;

    return RefreshIndicator(
      onRefresh: () => context.read<SavingsProvider>().fetchAll(),
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 16, 16, Spacing.navBarClearance(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _GoalCard(goal: goal, summary: summary),
            if (summary.pendingTransfer > 0 || summary.openTransfer != null) ...[
              const SizedBox(height: 16),
              _TransferCard(goal: goal, summary: summary),
            ],
            const SizedBox(height: 24),
            _StatsSection(
              thisMonth: summary.thisMonth,
              allTime: summary.allTime,
            ),
            const SizedBox(height: 24),
            _HistorySection(history: history),
          ],
        ),
      ),
    );
  }
}

class _GoalCard extends StatelessWidget {
  final SavingsGoal goal;
  final SavingsSummary summary;

  const _GoalCard({required this.goal, required this.summary});

  Future<void> _togglePause(BuildContext context) async {
    final pause = !summary.isPaused;
    final error = await context.read<SavingsProvider>().setPaused(pause);
    if (!context.mounted) return;
    if (error != null) {
      AppSnackBar.error(context, error);
    } else {
      AppSnackBar.success(
          context,
          pause
              ? 'Round-ups paused — spends from today won\'t be rounded up'
              : 'Round-ups resumed');
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: AppColors.gold,
      borderRadius: Radii.xlAll,
      blurSigma: 20,
      tintOpacityStart: 0.30,
      tintOpacityEnd: 0.10,
      borderOpacity: 0.20,
      boxShadow: AppShadows.coloredGlow(AppColors.gold, opacity: 0.14),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(savingsIconForKey(goal.icon), size: 40, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'SAVING FOR',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2,
                      ),
                    ),
                    Text(
                      goal.name,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              _EditGoalButton(goal: goal),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AnimatedNumber(
                value: goal.current,
                formatter: (v) => '₹${v.toStringAsFixed(0)}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 40,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10, left: 6),
                child: Text(
                  '/ ₹${goal.target.toStringAsFixed(0)}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(
                begin: 0, end: (goal.progressPercent / 100).clamp(0.0, 1.0)),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (context, animatedProgress, _) => ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: animatedProgress,
                minHeight: 12,
                backgroundColor: Colors.white.withOpacity(0.2),
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              AnimatedNumber(
                value: goal.progressPercent,
                formatter: (v) => '${v.toStringAsFixed(1)}% complete',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              AnimatedNumber(
                value: goal.remaining,
                formatter: (v) => '₹${v.toStringAsFixed(0)} to go',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (goal.estimatedMonthsToComplete != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.schedule, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    'Estimated: ${goal.estimatedMonthsToComplete} months at this pace',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (summary.pendingTransfer > 0) ...[
            const SizedBox(height: 8),
            Text(
              'Progress counts confirmed transfers. '
              '₹${summary.pendingTransfer.toStringAsFixed(0)} more is saved up but not moved yet.',
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.3),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(summary.isPaused ? Icons.pause_circle_outline : Icons.settings,
                  color: Colors.white70, size: 14),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  summary.isPaused
                      ? 'Round-ups paused'
                      : summary.thisMonth.capRemaining != null
                          ? 'Nearest ₹${goal.roundupLevel} · ₹${summary.thisMonth.capRemaining!.toStringAsFixed(0)} left this month'
                          : 'Rounding up to nearest ₹${goal.roundupLevel}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
              PressableScale(
                onTap: () => _togglePause(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(summary.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                          color: Colors.white, size: 14),
                      const SizedBox(width: 4),
                      Text(
                        summary.isPaused ? 'Resume' : 'Pause',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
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
// TRANSFER CARD — the real-money step. Round-ups are tracked
// virtually; this is what actually moves ₹ via a UPI deep link.
// ==========================================================
/// The UPI payment request both the deep-link button and the QR code
/// encode — same destination, same amount, two ways to hand it to a
/// UPI app (direct launch on this device, or scan from any device).
Uri _buildUpiUri(SavingsGoal goal, double amount) {
  return Uri(
    scheme: 'upi',
    host: 'pay',
    queryParameters: {
      'pa': goal.savingsUpiId!,
      'pn': goal.savingsUpiName,
      'am': amount.toStringAsFixed(2),
      'cu': 'INR',
      'tn': 'Round-up savings - ${goal.name}',
    },
  );
}

/// Frosted-glass dialog shell — matches the app's glassmorphism language
/// (used throughout for cards/banners) instead of a flat Material dialog.
/// Content supplies its own title/body/actions as a single Column.
Future<T?> _showGlassDialog<T>(
  BuildContext context,
  WidgetBuilder contentBuilder,
) {
  return showDialog<T>(
    context: context,
    barrierColor: Colors.black.withOpacity(0.55),
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: GlassContainer(
        color: AppColors.primary,
        borderRadius: Radii.xlAll,
        blurSigma: 26,
        tintOpacityStart: 0.22,
        tintOpacityEnd: 0.08,
        borderOpacity: 0.24,
        boxShadow: AppShadows.floating,
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: contentBuilder(dialogContext),
      ),
    ),
  );
}

/// Asks the user to confirm a transfer actually completed, then confirms
/// that transfer (goal progress moves only now). "Not yet" leaves it
/// open so it can be confirmed or cancelled later. Shared by the
/// deep-link flow and the QR flow.
Future<void> _confirmTransfer(BuildContext context, SavingsTransfer transfer) async {
  final amount = transfer.amount;
  final provider = context.read<SavingsProvider>();
  final confirmed = await _showGlassDialog<bool>(
    context,
    (dialogContext) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Transfer complete?',
          style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        Text(
          'Did you complete the ₹${amount.toStringAsFixed(0)} transfer in your UPI app?',
          textAlign: TextAlign.center,
          style: const TextStyle(
              color: AppColors.textSecondary, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 22),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.success,
              foregroundColor: AppColors.textOnPrimary,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Yes, done',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: double.infinity,
          height: 40,
          child: TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Not yet',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
        ),
      ],
    ),
  );

  if (confirmed != true || !context.mounted) return;

  try {
    final added = await provider.confirmTransfer(transfer.id);
    if (context.mounted) {
      AppSnackBar.success(context, '₹${added.toStringAsFixed(0)} added to your goal');
    }
  } catch (e) {
    if (context.mounted) {
      AppSnackBar.error(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }
}

class _TransferCard extends StatelessWidget {
  final SavingsGoal goal;
  final SavingsSummary summary;

  const _TransferCard({required this.goal, required this.summary});

  bool get _hasUpi => (goal.savingsUpiId ?? '').trim().isNotEmpty;
  SavingsTransfer? get _open => summary.openTransfer;
  double? get _minimum => summary.settings.minTransferAmount;

  /// Unsent round-ups are enough to start a transfer.
  bool get _canStart =>
      summary.unsentAmount > 0 && (_minimum == null || summary.unsentAmount >= _minimum!);

  /// Amount shown before a transfer is reserved.
  double get _displayAmount => _open?.amount ?? summary.unsentAmount;

  /// Reuse the open transfer, or reserve the waiting round-ups for a new
  /// one. Null when the backend refuses (shown to the user).
  Future<SavingsTransfer?> _reserve(BuildContext context) async {
    if (_open != null) return _open;
    final result = await context.read<SavingsProvider>().startTransfer();
    if (!context.mounted) return null;
    if (!result.ok) {
      AppSnackBar.error(context, result.message ?? 'Could not start the transfer');
      return null;
    }
    if (result.balanceCheck == 'unknown' || result.balanceCheck == 'stale') {
      AppSnackBar.info(context,
          "We couldn't check your latest balance — make sure you have enough before sending.");
    }
    return result.transfer;
  }

  Future<void> _cancel(BuildContext context) async {
    final open = _open;
    if (open == null) return;
    try {
      await context.read<SavingsProvider>().cancelTransfer(open.id);
      if (context.mounted) {
        AppSnackBar.info(context, 'Transfer cancelled — the round-ups are waiting again');
      }
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.error(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    final unsent = summary.unsentAmount;
    final String title = open != null
        ? '₹${open.amount.toStringAsFixed(0)} transfer in progress'
        : '₹${unsent.toStringAsFixed(0)} ready to save';
    final notes = <String>[
      if (open != null && unsent > 0)
        '₹${unsent.toStringAsFixed(0)} saved since then will go in the next transfer.',
      if (open == null && !_canStart && _minimum != null && unsent > 0)
        'Transfers start at ₹${_minimum!.toStringAsFixed(0)} — '
            '₹${(_minimum! - unsent).toStringAsFixed(0)} to go.',
      if (summary.alreadyTransferred > 0)
        '₹${summary.alreadyTransferred.toStringAsFixed(0)} transferred so far.',
    ];

    return GlassContainer(
      color: AppColors.gold,
      borderRadius: Radii.xlAll,
      blurSigma: 16,
      tintOpacityStart: 0.18,
      tintOpacityEnd: 0.05,
      borderOpacity: 0.18,
      boxShadow: AppShadows.coloredGlow(AppColors.gold, opacity: 0.10),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.gold.withOpacity(0.18),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                    open != null ? Icons.hourglass_top_rounded : Icons.account_balance_outlined,
                    color: AppColors.gold,
                    size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      !_hasUpi
                          ? 'Add your UPI ID to transfer it'
                          : open != null
                              ? 'Send it to ${goal.savingsUpiName}, then confirm'
                              : 'Transfer to ${goal.savingsUpiName}',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          for (final n in notes) ...[
            const SizedBox(height: 6),
            Text(n, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
          ],
          const SizedBox(height: 16),
          if (!_hasUpi)
            SizedBox(
              width: double.infinity,
              child: _TransferActionButton(
                label: 'Set Up UPI ID',
                icon: Icons.arrow_forward_rounded,
                onTap: () => Navigator.push(
                  context,
                  AppRoute(builder: (_) => const SavingsSetupScreen()),
                ),
              ),
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: _TransferActionButton(
                    label: 'Transfer Now',
                    icon: Icons.bolt_rounded,
                    onTap: open != null || _canStart ? () => _transferViaApp(context) : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _TransferActionButton(
                    label: 'Show QR',
                    icon: Icons.qr_code_rounded,
                    onTap: open != null || _canStart ? () => _showQr(context) : null,
                  ),
                ),
              ],
            ),
            if (open != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: () => _confirmTransfer(context, open),
                      icon: const Icon(Icons.check_circle_outline, size: 16, color: AppColors.success),
                      label: const Text("I've sent it",
                          style: TextStyle(color: AppColors.success, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: () => _cancel(context),
                      icon: const Icon(Icons.close_rounded, size: 16, color: AppColors.textSecondary),
                      label: const Text("Didn't send",
                          style: TextStyle(color: AppColors.textSecondary)),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _transferViaApp(BuildContext context) async {
    final transfer = await _reserve(context);
    if (transfer == null || !context.mounted) return;
    final uri = _buildUpiUri(goal, transfer.amount);

    try {
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) throw Exception('No UPI app available');
    } catch (_) {
      if (context.mounted) await _showNoUpiAppDialog(context);
      return;
    }

    if (!context.mounted) return;
    await _confirmTransfer(context, transfer);
  }

  Future<void> _showNoUpiAppDialog(BuildContext context) async {
    final showQrInstead = await _showGlassDialog<bool>(
      context,
      (dialogContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: AppColors.warning.withOpacity(0.16),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.qr_code_scanner_rounded,
                color: AppColors.warning, size: 26),
          ),
          const SizedBox(height: 14),
          const Text(
            'No UPI app found',
            style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          Text(
            "This device doesn't have a UPI app installed (GPay, PhonePe, Paytm...). "
            "You can still send the ₹${_displayAmount.toStringAsFixed(0)} by "
            "scanning a QR code with another phone that has one.",
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: AppColors.textSecondary, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.qr_code_rounded, size: 18),
              label: const Text('Show QR Instead',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.textOnPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel',
                  style: TextStyle(color: AppColors.textSecondary)),
            ),
          ),
        ],
      ),
    );

    if (showQrInstead == true && context.mounted) _showQr(context);
  }

  Future<void> _showQr(BuildContext context) async {
    final transfer = await _reserve(context);
    if (transfer == null || !context.mounted) return;
    final completed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.55),
      builder: (sheetContext) => _QrTransferSheet(
        goal: goal,
        pendingTransfer: transfer.amount,
      ),
    );
    if (completed == true && context.mounted) {
      await _confirmTransfer(context, transfer);
    }
  }
}

class _TransferActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap; // null = disabled

  const _TransferActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: ElevatedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.gold,
          foregroundColor: AppColors.textOnPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

// ==========================================================
// QR TRANSFER SHEET — same UPI payment as "Transfer Now", but as a
// scannable code. Useful when this device has no UPI app installed,
// or to scan with a different phone.
// ==========================================================
class _QrTransferSheet extends StatelessWidget {
  final SavingsGoal goal;
  final double pendingTransfer;

  const _QrTransferSheet({required this.goal, required this.pendingTransfer});

  @override
  Widget build(BuildContext context) {
    final uri = _buildUpiUri(goal, pendingTransfer);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    // Glass runs to the bottom edge; the home-indicator inset is padding
    // inside it (a SafeArea around it left an empty strip under the sheet).
    return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: GlassContainer(
          color: AppColors.primary,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          blurSigma: 26,
          tintOpacityStart: 0.22,
          tintOpacityEnd: 0.08,
          borderOpacity: 0.20,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              24,
              20,
              24,
              24 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Scan to transfer ₹${pendingTransfer.toStringAsFixed(0)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'to ${goal.savingsUpiName} · ${goal.savingsUpiId}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: AppColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: QrImageView(
                    data: uri.toString(),
                    version: QrVersions.auto,
                    size: 190,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Scan with any UPI app — GPay, PhonePe, Paytm, or your bank app',
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(color: AppColors.textSecondary, fontSize: 12),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.textOnPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      "I've completed the transfer",
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text(
                      'Close',
                      style: TextStyle(
                          color: AppColors.textSecondary, fontSize: 14),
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

class _StatsSection extends StatelessWidget {
  final SavingsPeriodStats thisMonth;
  final SavingsPeriodStats allTime;

  const _StatsSection({required this.thisMonth, required this.allTime});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Statistics',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _StatCard(
                title: 'This Month',
                value: thisMonth.totalSaved,
                subtitle: '${thisMonth.roundupCount} round-ups',
                color: AppColors.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                title: 'All Time',
                value: allTime.totalSaved,
                subtitle: '${allTime.roundupCount} round-ups',
                color: AppColors.gold,
              ),
            ),
          ],
        ),
        if (thisMonth.avgPerRoundup > 0) ...[
          const SizedBox(height: 12),
          GlassContainer(
            color: AppColors.warning,
            borderRadius: Radii.mdAll,
            blurSigma: 16,
            tintOpacityStart: 0.12,
            tintOpacityEnd: 0.04,
            borderOpacity: 0.18,
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Icon(Icons.trending_up,
                    color: AppColors.warning, size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Avg ₹${thisMonth.avgPerRoundup.toStringAsFixed(2)} per round-up',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Text(
                        'Small change is adding up!',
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
        ],
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  final String title;
  final double value;
  final String subtitle;
  final Color color;

  const _StatCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: color,
      borderRadius: Radii.lgAll,
      blurSigma: 10,
      tintOpacityStart: 0.08,
      tintOpacityEnd: 0.03,
      borderOpacity: 0.16,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          AnimatedNumber(
            value: value,
            formatter: (v) => '₹${v.toStringAsFixed(0)}',
            style: TextStyle(
              color: color,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

const _monthAbbr = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

class _HistorySection extends StatelessWidget {
  final List<RoundUp> history;

  const _HistorySection({required this.history});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Recent Round-ups',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            AnimatedNumber(
              value: history.length.toDouble(),
              formatter: (v) => '${v.toStringAsFixed(0)} total',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (history.isEmpty)
          const GlassContainer(
            color: AppColors.primary,
            borderRadius: Radii.lgAll,
            blurSigma: 8,
            tintOpacityStart: 0.06,
            tintOpacityEnd: 0.02,
            borderOpacity: 0.10,
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text(
                'No round-ups yet.\nAdd transactions and they will appear here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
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
            boxShadow: AppShadows.coloredGlow(AppColors.primary, opacity: 0.08),
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: history.length,
              separatorBuilder: (_, __) =>
                  const Divider(color: AppColors.divider, height: 1),
              itemBuilder: (context, index) {
                final r = history[index];
                final date = r.date;
                final parts = <String>[
                  if (date != null) '${date.day} ${_monthAbbr[date.month - 1]}',
                  '₹${r.originalAmount.toStringAsFixed(0)} → ₹${r.roundedAmount.toStringAsFixed(0)}',
                  if (r.skipLabel != null) r.skipLabel!,
                ];
                return ListTile(
                  leading: Icon(r.icon,
                      size: 24,
                      color: r.isSkipped ? AppColors.textSecondary : AppColors.primary),
                  title: Text(
                    r.displayMerchant,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    parts.join(' · '),
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: (r.isSkipped ? AppColors.textSecondary : AppColors.primary)
                          .withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      r.isSkipped ? '—' : '+₹${r.roundupSaved.toStringAsFixed(0)}',
                      style: TextStyle(
                        color: r.isSkipped ? AppColors.textSecondary : AppColors.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
