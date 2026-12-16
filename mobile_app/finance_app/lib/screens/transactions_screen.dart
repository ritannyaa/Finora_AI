import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../constants/app_categories.dart';
import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_strings.dart';
import '../constants/app_text.dart';
import '../models/transaction_model.dart';
import '../providers/transaction_provider.dart';
import '../services/notification_service.dart';
import '../utils/merchant_icon.dart';
import '../widgets/animated_number.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/error_widget.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_icon_button.dart';
import '../widgets/shimmer.dart';
import '../widgets/skeleton.dart';

class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: SafeArea(
          // bottom:false — the floating nav bar handles its own bottom
          // safe-area inset internally; this screen's scrollable content
          // needs the full extended height (see Spacing.navBarClearance)
          // to actually reach behind the nav bar instead of stopping
          // short of it, matching how the Home tab already behaves.
          bottom: false,
          child: Consumer<TransactionProvider>(
            builder: (context, provider, _) {
              if (provider.isLoading) {
                return const _TransactionsSkeleton();
              }
              if (provider.hasError) {
                return AppErrorWidget(
                  message: provider.errorMessage ?? AppStrings.error,
                  onRetry: () => provider.refresh(),
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(AppStrings.tabTransactions, style: AppText.h1),
                        const Spacer(),
                        AnimatedNumber(
                          value: provider.totalCount.toDouble(),
                          formatter: (v) => '${v.toStringAsFixed(0)} total',
                          style: AppText.caption,
                        ),
                        if (provider.hasData) ...[
                          Spacing.hSm,
                          _DeleteDataButton(source: provider.selectedSource),
                        ],
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                    child: _FilterChipsRow(
                      selected: provider.showReviewOnly ? null : provider.selectedSource,
                      reviewSelected: provider.showReviewOnly,
                      reviewCount: provider.reviewCount,
                      onReview: () => provider.setReviewOnly(true),
                      onSelect: (source) {
                        provider.setReviewOnly(false);
                        provider.fetchTransactions(source: source);
                      },
                    ),
                  ),
                  Spacing.vMd,
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: provider.refresh,
                      color: AppColors.primary,
                      backgroundColor: AppColors.surface,
                      child: provider.visibleTransactions.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [
                                const SizedBox(height: 120),
                                Center(
                                  child: Column(
                                    children: [
                                      Icon(
                                        provider.showReviewOnly
                                            ? Icons.task_alt
                                            : provider.selectedSource == 'sms'
                                                ? Icons.sms_outlined
                                                : Icons.receipt_long,
                                        size: 56,
                                        color: AppColors.textHint,
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        provider.showReviewOnly
                                            ? 'All caught up — nothing to review'
                                            : provider.selectedSource == 'sms'
                                                ? 'No SMS transactions yet'
                                                : AppStrings.noTransactions,
                                        style: AppText.caption,
                                      ),
                                      if (!provider.showReviewOnly &&
                                          provider.selectedSource == 'sms') ...[
                                        const SizedBox(height: 20),
                                        const _GenerateSmsButton(),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : SingleChildScrollView(
                              // The scrollable area (not the card) is what
                              // extends the full Expanded height and gives
                              // bottom clearance for the nav bar — so a
                              // short list's card sizes itself to its real
                              // content (no empty stretched glass box),
                              // while a long list still naturally scrolls
                              // its card's tail end behind the nav pill.
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: EdgeInsets.fromLTRB(Spacing.lg, 0,
                                  Spacing.lg, Spacing.navBarClearance(context)),
                              child: GlassContainer(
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
                                  itemCount: provider.visibleTransactions.length,
                                  separatorBuilder: (_, __) => Divider(
                                    height: 1,
                                    color: AppColors.divider.withOpacity(0.5),
                                    indent: 68,
                                  ),
                                  itemBuilder: (context, index) {
                                    return _TransactionRow(
                                      transaction: provider.visibleTransactions[index],
                                    );
                                  },
                                ),
                              ),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// ==========================================================
// GENERATE SMS — demo button shown only on the SMS filter's empty
// state. Disappears once SMS transactions exist (hasData flips true
// after the batch lands); reappears if they're all deleted.
// ==========================================================
class _GenerateSmsButton extends StatefulWidget {
  const _GenerateSmsButton();

  @override
  State<_GenerateSmsButton> createState() => _GenerateSmsButtonState();
}

class _GenerateSmsButtonState extends State<_GenerateSmsButton> {
  bool _generating = false;

  Future<void> _generate() async {
    setState(() => _generating = true);
    try {
      await NotificationService.simulateSmsBatch();
      if (mounted) {
        await context.read<TransactionProvider>().refresh();
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ElevatedButton.icon(
      onPressed: _generating ? null : _generate,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.textOnPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: _generating
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.textOnPrimary,
              ),
            )
          : const Icon(Icons.sms_outlined, size: 18),
      label: Text(_generating ? 'Generating...' : 'Generate SMS'),
    );
  }
}

// ==========================================================
// DELETE DATA — clears transactions (scoped to the active filter,
// or everything when "All" is selected), behind a confirmation dialog.
// ==========================================================
class _DeleteDataButton extends StatelessWidget {
  final String? source;

  const _DeleteDataButton({required this.source});

  String get _scopeLabel => source == null ? 'all transactions' : '${source!.toUpperCase()} transactions';

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () => _confirmAndDelete(context),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: AppColors.error.withOpacity(0.12),
          borderRadius: Radii.smAll,
        ),
        child: const Icon(Icons.delete_outline, color: AppColors.error, size: 18),
      ),
    );
  }

  Future<void> _confirmAndDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.55),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: GlassContainer(
          color: AppColors.error,
          borderRadius: Radii.xlAll,
          blurSigma: 26,
          tintOpacityStart: 0.22,
          tintOpacityEnd: 0.08,
          borderOpacity: 0.24,
          boxShadow: AppShadows.floating,
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Delete transactions?', style: TextStyle(color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Text(
                'This will permanently delete $_scopeLabel. This cannot be undone.',
                style: const TextStyle(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('Cancel', style: TextStyle(color: AppColors.textSecondary)),
                  ),
                  TextButton(
                    onPressed: () {
                      HapticFeedback.mediumImpact();
                      Navigator.of(dialogContext).pop(true);
                    },
                    child: const Text('Delete', style: TextStyle(color: AppColors.error)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true || !context.mounted) return;

    final provider = context.read<TransactionProvider>();
    final deleted = await provider.deleteTransactions(source: source);

    if (context.mounted) {
      if (deleted > 0) {
        AppSnackBar.success(
            context, 'Deleted $deleted transaction${deleted == 1 ? '' : 's'}');
      } else {
        AppSnackBar.info(context, 'Nothing to delete');
      }
    }
  }
}

// ==========================================================
// FILTER CHIPS — source picker (replaces the old bottom sheet)
// ==========================================================
class _FilterChipsRow extends StatelessWidget {
  final String? selected;
  final ValueChanged<String?> onSelect;
  final bool reviewSelected;
  final int reviewCount;
  final VoidCallback onReview;

  const _FilterChipsRow({
    required this.selected,
    required this.onSelect,
    required this.reviewSelected,
    required this.reviewCount,
    required this.onReview,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          if (reviewCount > 0 || reviewSelected) ...[
            _FilterChip(
              label: 'Review ($reviewCount)',
              icon: Icons.flag_outlined,
              selected: reviewSelected,
              accent: AppColors.warning,
              onTap: onReview,
            ),
            Spacing.hSm,
          ],
          _FilterChip(
            label: 'All',
            icon: Icons.all_inclusive,
            selected: selected == null && !reviewSelected,
            onTap: () => onSelect(null),
          ),
          Spacing.hSm,
          _FilterChip(
            label: 'CSV',
            icon: Icons.file_copy_outlined,
            selected: selected == 'csv',
            onTap: () => onSelect('csv'),
          ),
          Spacing.hSm,
          _FilterChip(
            label: 'PDF',
            icon: Icons.picture_as_pdf_outlined,
            selected: selected == 'pdf',
            onTap: () => onSelect('pdf'),
          ),
          Spacing.hSm,
          _FilterChip(
            label: 'SMS',
            icon: Icons.sms_outlined,
            selected: selected == 'sms',
            onTap: () => onSelect('sms'),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final Color accent;

  const _FilterChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.accent = AppColors.primary,
  });

  @override
  Widget build(BuildContext context) {
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 14,
          color: selected ? accent : AppColors.textSecondary,
        ),
        Spacing.hXs,
        Text(
          label,
          style: AppText.caption.copyWith(
            color: selected ? accent : AppColors.textSecondary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );

    return PressableScale(
      onTap: onTap,
      child: selected
          ? GlassContainer(
              color: accent,
              borderRadius: Radii.pillAll,
              blurSigma: 10,
              tintOpacityStart: 0.20,
              tintOpacityEnd: 0.06,
              borderOpacity: 0.3,
              padding: const EdgeInsets.symmetric(
                  horizontal: Spacing.md, vertical: Spacing.sm),
              child: content,
            )
          : Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: Spacing.md, vertical: Spacing.sm),
              decoration: BoxDecoration(
                borderRadius: Radii.pillAll,
                border: Border.all(color: AppColors.divider),
              ),
              child: content,
            ),
    );
  }
}

// ==========================================================
// TRANSACTION ROW
// ==========================================================
class _TransactionRow extends StatelessWidget {
  final TransactionModel transaction;

  const _TransactionRow({required this.transaction});

  Color get _sourceColor {
    switch (transaction.source.toLowerCase()) {
      case 'csv':
        return AppColors.info;
      case 'pdf':
        return AppColors.gold;
      case 'sms':
        return AppColors.success;
      default:
        return AppColors.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final amount = transaction.formattedAmount;
    return InkWell(
      onTap: () => _CategorySheet.show(context, transaction),
      child: Padding(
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
              merchantIcon(transaction.displayName),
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
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: _sourceColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Spacing.hXs,
                    Flexible(
                      child: Text(
                        '${transaction.source.toUpperCase()} · ${transaction.relativeDate}'
                        ' · ${AppCategories.label(transaction.category)}'
                        '${transaction.needsReview ? ' · ${_reviewHeadline(transaction)}' : ''}',
                        style: AppText.caption.copyWith(
                          fontSize: 11,
                          color: transaction.needsReview ? AppColors.warning : null,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Spacing.hSm,
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                amount.isNotEmpty ? amount : '—',
                style: AppText.title.copyWith(
                  fontSize: 15,
                  color: transaction.isCredit ? AppColors.success : null,
                ),
              ),
              if (transaction.processed) ...[
                Spacing.vXs,
                const Icon(Icons.check_circle,
                    color: AppColors.success, size: 14),
              ],
            ],
          ),
        ],
      ),
      ),
    );
  }
}

// ==========================================================
// REVIEW REASONS — wording shared by the row and the sheet
// ==========================================================
const Map<String, String> _reasonTitles = {
  'possible_duplicate': 'Possible duplicate',
  'unmatched_refund': 'Refund without a matching purchase',
  'suspicious_recurring': 'Recurring charge from an unknown payee',
  'unknown_merchant': 'Merchant not recognised',
  'uncertain_category': 'Category uncertain',
  'ai_extracted': 'Read by AI',
};

const Map<String, String> _reasonHelp = {
  'possible_duplicate':
      'Another transaction has the same amount within two days. Remove this one if it is the same payment, or confirm to keep both.',
  'unmatched_refund':
      'We could not find the purchase this refund belongs to. Confirm it, or dismiss if it is not a refund.',
  'suspicious_recurring':
      'This payee charges a fixed amount on a regular schedule but we could not identify it. Check you recognise it.',
  'unknown_merchant':
      'The bank text did not match a merchant we know. Rename it so future imports use your name.',
  'uncertain_category': 'Pick the right category — we will remember it for this merchant.',
  'ai_extracted': 'The format was not recognised, so AI read this row. Check the amount and date.',
};

// Most important reason first.
const List<String> _reasonOrder = [
  'possible_duplicate',
  'suspicious_recurring',
  'unmatched_refund',
  'unknown_merchant',
  'uncertain_category',
  'ai_extracted',
];

String _reviewHeadline(TransactionModel t) {
  for (final r in _reasonOrder) {
    if (t.reviewReasons.contains(r)) return _reasonTitles[r]!.toLowerCase();
  }
  return 'review';
}

String _methodLabel(String? method) {
  switch (method) {
    case 'alias':
    case 'alias_vpa':
    case 'bank_rule':
      return 'matched a known merchant';
    case 'alias_description':
      return 'found in the description';
    case 'fuzzy':
      return 'close spelling match';
    case 'ambiguous':
      return 'several merchants mentioned';
    case 'person':
      return 'looks like a person';
    case 'gateway':
      return 'only the payment app is visible';
    case 'text':
      return 'taken from the bank text';
    default:
      return 'not identified';
  }
}

// ==========================================================
// CATEGORY CORRECTION SHEET (+ review actions for flagged rows)
// ==========================================================
class _CategorySheet extends StatefulWidget {
  final TransactionModel transaction;

  const _CategorySheet({required this.transaction});

  static Future<void> show(BuildContext context, TransactionModel transaction) {
    HapticFeedback.selectionClick();
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.55),
      builder: (_) => ChangeNotifierProvider.value(
        value: context.read<TransactionProvider>(),
        child: _CategorySheet(transaction: transaction),
      ),
    );
  }

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  bool _applyToMerchant = true;
  bool _saving = false;

  Future<void> _select(String slug) async {
    if (_saving) return;
    if (slug == widget.transaction.category) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    final provider = context.read<TransactionProvider>();
    final applyAll = _applyToMerchant && widget.transaction.merchantKey != null;
    try {
      if (widget.transaction.needsReview && widget.transaction.reviewStatus == 'pending') {
        await provider.resolveReview(widget.transaction, 'correct',
            category: slug, applyToMerchant: applyAll);
      } else {
        await provider.updateCategory(widget.transaction, slug,
            applyToMerchant: applyAll);
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      AppSnackBar.success(context, 'Moved to ${AppCategories.label(slug)}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppSnackBar.error(context, 'Could not update category: $e');
    }
  }

  Future<void> _review(String action, String done) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await context.read<TransactionProvider>().resolveReview(widget.transaction, action);
      if (!mounted) return;
      Navigator.of(context).pop();
      AppSnackBar.success(context, done);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppSnackBar.error(context, '$e'.replaceFirst(RegExp(r'^ApiException\(\d+\): '), ''));
    }
  }

  Future<void> _rename() async {
    if (_saving) return;
    // The dialog owns its TextEditingController (see _RenameMerchantDialog),
    // so the controller is disposed only after the dialog's closing
    // animation finishes — never while its TextField is still on screen.
    final name = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.55),
      builder: (_) => _RenameMerchantDialog(
        currentName: widget.transaction.displayName,
        bankText: widget.transaction.merchantRaw,
      ),
    );
    if (name == null || name.isEmpty || name == widget.transaction.displayName || !mounted) return;
    setState(() => _saving = true);
    try {
      await context.read<TransactionProvider>().resolveReview(
            widget.transaction,
            'correct',
            merchantName: name,
            applyToMerchant: _applyToMerchant && widget.transaction.merchantKey != null,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      AppSnackBar.success(context, 'Renamed to $name');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppSnackBar.error(context,
          'Could not rename: ${'$e'.replaceFirst(RegExp(r'^ApiException\(\d+\): '), '')}');
    }
  }

  static const _sectionLabelStyle = TextStyle(
    color: AppColors.textSecondary,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.8,
  );

  /// Tonal full-width action, same look as the subscription card buttons.
  Widget _actionButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 42,
      child: ElevatedButton.icon(
        onPressed: _saving ? null : onTap,
        icon: Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        style: ElevatedButton.styleFrom(
          backgroundColor: color.withOpacity(0.15),
          foregroundColor: color,
          disabledBackgroundColor: color.withOpacity(0.06),
          disabledForegroundColor: color.withOpacity(0.4),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }

  Widget _reviewSection(TransactionModel t) {
    final reasons = _reasonOrder.where(t.reviewReasons.contains).toList();
    final dup = t.reviewDetails?['possible_duplicate'];
    return GlassContainer(
      color: AppColors.warning,
      borderRadius: Radii.lgAll,
      blurSigma: 12,
      tintOpacityStart: 0.14,
      tintOpacityEnd: 0.04,
      borderOpacity: 0.20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final r in reasons) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: AppColors.warning.withOpacity(0.16),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.flag_rounded, size: 16, color: AppColors.warning),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _reasonTitles[r]!,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _reasonHelp[r]!,
                        style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (dup is Map && dup['date'] != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.05),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.compare_arrows_rounded, size: 16, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Matches ${dup['description'] ?? 'a transaction'} · ${dup['date']}'
                      '${dup['source'] != null ? ' · ${dup['source'].toString().toUpperCase()}' : ''}',
                      style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              if (t.isPossibleDuplicate) ...[
                Expanded(
                  child: _actionButton(
                    label: 'Remove',
                    icon: Icons.delete_outline_rounded,
                    color: AppColors.error,
                    onTap: () => _review('remove_duplicate', 'Duplicate removed'),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: _actionButton(
                  label: t.isPossibleDuplicate ? 'Keep both' : 'Looks right',
                  icon: Icons.check_rounded,
                  color: AppColors.success,
                  onTap: () => _review('confirm', 'Marked as correct'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: TextButton(
              onPressed: _saving ? null : () => _review('dismiss', 'Flag dismissed'),
              child: const Text('Dismiss flag', style: TextStyle(color: AppColors.textSecondary)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _categoryGrid(String current) {
    const spacing = 10.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - spacing * 2) / 3;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final slug in AppCategories.slugs)
              SizedBox(
                width: width,
                child: _CategoryTile(
                  slug: slug,
                  selected: slug == current,
                  onTap: _saving ? null : () => _select(slug),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.transaction;
    final current = (t.category ?? 'other').toLowerCase();
    final catColor = AppColors.getCategoryColor(current);
    final showIdentity = t.merchantRaw != null &&
        t.merchantRaw!.trim().toLowerCase() != t.displayName.trim().toLowerCase();
    final flagged = t.needsReview && t.reviewStatus == 'pending';
    // The glass runs to the very bottom edge; the home-indicator inset is
    // added as padding inside it instead of a SafeArea around it (which
    // left an empty strip under the sheet).
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: GlassContainer(
          color: AppColors.primary,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          blurSigma: 26,
          tintOpacityStart: 0.22,
          tintOpacityEnd: 0.08,
          borderOpacity: 0.20,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // ---- header ----
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: catColor.withOpacity(0.16),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(AppCategories.icon(current), color: catColor, size: 22),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${t.formattedAmount} · ${t.relativeDate} · ${AppCategories.label(current)}',
                            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    if (t.merchantKey != null)
                      GlassIconButton(
                        icon: Icons.edit_rounded,
                        size: 36,
                        iconSize: 16,
                        onTap: _rename,
                      ),
                  ],
                ),

                // ---- how the merchant was identified ----
                if (showIdentity || t.merchantMatchMethod != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.05),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white.withOpacity(0.06)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.account_balance_outlined, size: 16, color: AppColors.textSecondary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (showIdentity)
                                Text(
                                  'Bank text: "${t.merchantRaw}"',
                                  style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
                                ),
                              if (t.merchantMatchMethod != null)
                                Text(
                                  '${_methodLabel(t.merchantMatchMethod)[0].toUpperCase()}'
                                  '${_methodLabel(t.merchantMatchMethod).substring(1)}'
                                  '${t.merchantConfidence != null ? ' · ${(t.merchantConfidence! * 100).round()}% sure' : ''}',
                                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (flagged) ...[
                  const SizedBox(height: 16),
                  _reviewSection(t),
                ],

                // ---- categories ----
                const SizedBox(height: 22),
                const Text('CATEGORY', style: _sectionLabelStyle),
                const SizedBox(height: 10),
                _categoryGrid(current),

                if (t.merchantKey != null) ...[
                  const SizedBox(height: 16),
                  GlassContainer(
                    color: AppColors.primary,
                    borderRadius: Radii.lgAll,
                    blurSigma: 12,
                    tintOpacityStart: 0.08,
                    tintOpacityEnd: 0.03,
                    borderOpacity: 0.14,
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Apply to all ${t.displayName} transactions',
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Also used for future imports',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _applyToMerchant,
                          activeColor: AppColors.primary,
                          onChanged: _saving ? null : (v) => setState(() => _applyToMerchant = v),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_saving) ...[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      color: AppColors.primary,
                      backgroundColor: AppColors.primary.withOpacity(0.15),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
  }
}

/// One category option in the sheet: tinted icon + label, highlighted in
/// the category's own colour when selected.
class _CategoryTile extends StatelessWidget {
  final String slug;
  final bool selected;
  final VoidCallback? onTap;

  const _CategoryTile({required this.slug, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = AppColors.getCategoryColor(slug);
    return PressableScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? color.withOpacity(0.18) : Colors.white.withOpacity(0.04),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? color.withOpacity(0.7) : Colors.white.withOpacity(0.08),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(AppCategories.icon(slug), size: 18, color: color),
                ),
                if (selected)
                  Positioned(
                    right: -4,
                    top: -4,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      child: const Icon(Icons.check, size: 11, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              AppCategories.label(slug),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? AppColors.textPrimary : AppColors.textSecondary,
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================================
// SKELETON — shown while transactions are first loading
// ==========================================================
class _TransactionsSkeleton extends StatelessWidget {
  const _TransactionsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(
              Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
          child: Row(
            children: [
              SkeletonBox(width: 140, height: 28),
              Spacer(),
              SkeletonBox(width: 60, height: 12),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: Spacing.lg),
          child: Row(
            children: [
              SkeletonBox(width: 56, height: 30, borderRadius: Radii.pillAll),
              Spacing.hSm,
              SkeletonBox(width: 56, height: 30, borderRadius: Radii.pillAll),
              Spacing.hSm,
              SkeletonBox(width: 56, height: 30, borderRadius: Radii.pillAll),
            ],
          ),
        ),
        Spacing.vMd,
        Expanded(
          child: Shimmer(
            child: Padding(
              padding: Spacing.pageHorizontal,
              child: SkeletonCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: List.generate(
                    7,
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
                                SkeletonBox(width: 130, height: 13),
                                Spacing.vXs,
                                SkeletonBox(width: 90, height: 11),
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
            ),
          ),
        ),
      ],
    );
  }
}

/// Rename dialog for a merchant. Stateful so it owns — and disposes — its
/// own TextEditingController when the route is fully gone. Disposing the
/// controller from the caller right after `showDialog` returns crashes:
/// the pop animation is still running and the TextField still uses it
/// (`_dependents.isEmpty` / "used after being disposed").
class _RenameMerchantDialog extends StatefulWidget {
  final String currentName;
  final String? bankText;

  const _RenameMerchantDialog({required this.currentName, this.bankText});

  @override
  State<_RenameMerchantDialog> createState() => _RenameMerchantDialogState();
}

class _RenameMerchantDialogState extends State<_RenameMerchantDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.currentName);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canSave {
    final name = _controller.text.trim();
    return name.isNotEmpty && name != widget.currentName;
  }

  void _save() {
    if (!_canSave) return;
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(_controller.text.trim());
  }

  void _cancel() {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final bank = widget.bankText?.trim();
    return Dialog(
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.16),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.edit_rounded, color: AppColors.primary, size: 24),
            ),
            const SizedBox(height: 14),
            const Text(
              'Rename merchant',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              bank != null && bank.isNotEmpty && bank != widget.currentName
                  ? 'Bank shows "$bank". Future imports will use your name.'
                  : 'Future imports from this merchant will use your name.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _controller,
              autofocus: true,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              cursorColor: AppColors.primary,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              decoration: InputDecoration(
                hintText: 'e.g. Corner Bakery',
                hintStyle: const TextStyle(color: AppColors.textHint),
                counterStyle: const TextStyle(color: AppColors.textHint, fontSize: 11),
                filled: true,
                fillColor: AppColors.surface.withOpacity(0.6),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                prefixIcon: const Icon(Icons.storefront_outlined, color: AppColors.textSecondary, size: 20),
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary, size: 18),
                        onPressed: _controller.clear,
                      ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.divider),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                onPressed: _canSave ? _save : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textOnPrimary,
                  disabledBackgroundColor: AppColors.primary.withOpacity(0.25),
                  disabledForegroundColor: AppColors.textOnPrimary.withOpacity(0.6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 40,
              child: TextButton(
                onPressed: _cancel,
                child: const Text('Cancel', style: TextStyle(color: AppColors.textSecondary)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
