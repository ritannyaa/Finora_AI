import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text.dart';
import 'glass_container.dart';
import 'glass_icon_button.dart';
import 'finora_ai_icon.dart';

/// ₹ with Indian digit grouping (₹1,00,000). Paise only when asked.
String formatInr(double? v, {int decimals = 0}) {
  if (v == null) return '—';
  final f = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: decimals);
  return f.format(v);
}

String formatShortDate(DateTime? d) => d == null ? '—' : DateFormat('d MMM').format(d);
String formatMonthYear(DateTime? d) => d == null ? '—' : DateFormat('MMM yyyy').format(d);

Color severityColor(String severity) {
  switch (severity) {
    case 'high':
      return AppColors.error;
    case 'medium':
      return AppColors.warning;
    default:
      return AppColors.info;
  }
}

/// Where a figure comes from, shown next to it so users can always tell
/// real data from predictions, AI wording and what-if results.
enum Provenance { actual, forecast, ai, suggestion, hypothetical }

class ProvenanceChip extends StatelessWidget {
  final Provenance kind;
  final String? label;

  const ProvenanceChip(this.kind, {super.key, this.label});

  @override
  Widget build(BuildContext context) {
    final (Color color, IconData? icon, String text) = switch (kind) {
      Provenance.actual => (AppColors.primary, Icons.verified_outlined, 'Actual'),
      Provenance.forecast => (AppColors.info, Icons.timeline_rounded, 'Forecast'),
      Provenance.ai => (AppColors.primaryLight, null, 'AI-worded'),
      Provenance.suggestion => (AppColors.gold, Icons.lightbulb_outline_rounded, 'Suggestion'),
      Provenance.hypothetical => (AppColors.gold, Icons.science_outlined, 'Hypothetical'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: Radii.pillAll,
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon == null
              ? FinoraAiIcon(size: 11, color: color)
              : Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text((label ?? text).toUpperCase(), style: AppText.label.copyWith(color: color, fontSize: 9.5)),
        ],
      ),
    );
  }
}

class ConfidenceBadge extends StatelessWidget {
  final String level; // high | medium | low

  const ConfidenceBadge(this.level, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = switch (level) {
      'high' => AppColors.primary,
      'medium' => AppColors.warning,
      _ => AppColors.textSecondary,
    };
    final bars = switch (level) { 'high' => 3, 'medium' => 2, _ => 1 };
    return Tooltip(
      message: 'How much history and data this estimate rests on',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: 4,
              height: 6.0 + i * 3,
              margin: const EdgeInsets.only(right: 2),
              decoration: BoxDecoration(
                color: i < bars ? color : AppColors.border,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          const SizedBox(width: 4),
          Text('${level[0].toUpperCase()}${level.substring(1)} confidence',
              style: AppText.caption.copyWith(color: color, fontSize: 11)),
        ],
      ),
    );
  }
}

/// Header for pushed intelligence screens: back button + title + actions.
class IntelHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  const IntelHeader({super.key, required this.title, this.subtitle, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
      child: Row(
        children: [
          GlassIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            iconSize: 16,
            onTap: () => Navigator.pop(context),
          ),
          Spacing.hMd,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.h2, overflow: TextOverflow.ellipsis),
                if (subtitle != null) Text(subtitle!, style: AppText.caption),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Scaffold used by every intelligence screen (same glow background as the app).
class IntelScaffold extends StatelessWidget {
  final Widget header;
  final Widget body;
  final Widget? floatingActionButton;

  const IntelScaffold({super.key, required this.header, required this.body, this.floatingActionButton});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: floatingActionButton,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: SafeArea(
          bottom: false,
          child: Column(children: [header, Expanded(child: body)]),
        ),
      ),
    );
  }
}

class IntelCard extends StatelessWidget {
  final Widget child;
  final Color color;
  final EdgeInsetsGeometry padding;

  const IntelCard({
    super.key,
    required this.child,
    this.color = AppColors.primary,
    this.padding = const EdgeInsets.all(Spacing.lg),
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      color: color,
      borderRadius: Radii.xlAll,
      blurSigma: 16,
      tintOpacityStart: 0.12,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.16,
      padding: padding,
      child: child,
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const SectionTitle(this.title, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Row(
        children: [
          Expanded(child: Text(title, style: AppText.title)),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Inline notice for a section that couldn't load or has nothing yet.
class InlineNotice extends StatelessWidget {
  final IconData icon;
  final String message;
  final Color color;
  final VoidCallback? onRetry;

  const InlineNotice({
    super.key,
    required this.message,
    this.icon = Icons.info_outline_rounded,
    this.color = AppColors.info,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return IntelCard(
      color: color,
      padding: const EdgeInsets.all(Spacing.md),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          Spacing.hMd,
          Expanded(child: Text(message, style: AppText.caption.copyWith(color: AppColors.textPrimary))),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// Bulleted list of the assumptions behind an estimate.
class AssumptionsList extends StatelessWidget {
  final List<String> items;
  final String title;

  const AssumptionsList(this.items, {super.key, this.title = 'How this was estimated'});

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: Spacing.sm),
        iconColor: AppColors.textSecondary,
        collapsedIconColor: AppColors.textSecondary,
        title: Text(title, style: AppText.caption.copyWith(fontWeight: FontWeight.w600)),
        children: [
          for (final a in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('•  ', style: AppText.caption),
                  Expanded(child: Text(a, style: AppText.caption)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Small round badge with a count (bell icon on the dashboard).
class CountBadge extends StatelessWidget {
  final int count;
  final Widget child;

  const CountBadge({super.key, required this.count, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (count > 0)
          Positioned(
            right: -2,
            top: -2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              constraints: const BoxConstraints(minWidth: 18),
              decoration: BoxDecoration(
                color: AppColors.error,
                borderRadius: Radii.pillAll,
                border: Border.all(color: AppColors.background, width: 1.5),
              ),
              child: Text(count > 99 ? '99+' : '$count',
                  textAlign: TextAlign.center,
                  style: AppText.label.copyWith(color: Colors.white, fontSize: 10, letterSpacing: 0)),
            ),
          ),
      ],
    );
  }
}
