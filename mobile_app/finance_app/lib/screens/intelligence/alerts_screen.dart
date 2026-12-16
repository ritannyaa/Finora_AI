import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_categories.dart';
import '../../constants/app_colors.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_text.dart';
import '../../models/financial_alert_model.dart';
import '../../providers/intelligence_provider.dart';
import '../../services/api_service.dart';
import '../../services/intelligence_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/intelligence_widgets.dart';

/// Inbox of unusual spending, cash-flow warnings and insights.
class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  String? _kind; // null = all

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<IntelligenceProvider>().refreshAlerts());
  }

  Future<void> _act(FinancialAlert a, String action) async {
    try {
      await context.read<IntelligenceProvider>().updateAlert(a, action);
      if (!mounted) return;
      if (action == 'expected') {
        AppSnackBar.success(context, 'Got it — payments like this won\'t be flagged again');
      } else if (action == 'dismiss') {
        AppSnackBar.info(context, 'Alert dismissed');
      }
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<IntelligenceProvider>();
    final alerts = p.alerts.where((a) => _kind == null || a.kind == _kind).toList()
      ..sort((a, b) {
        const rank = {'high': 0, 'medium': 1, 'low': 2};
        final r = (rank[a.severity] ?? 3).compareTo(rank[b.severity] ?? 3);
        return r != 0 ? r : (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0));
      });

    return IntelScaffold(
      header: IntelHeader(
        title: 'Alerts',
        subtitle: p.unreadCount > 0 ? '${p.unreadCount} new' : 'You\'re all caught up',
        actions: [
          if (p.unreadCount > 0)
            IconButton(
              tooltip: 'Mark all as read',
              icon: const Icon(Icons.done_all_rounded, color: AppColors.textPrimary),
              onPressed: () => p.markAllSeen(),
            ),
          IconButton(
            tooltip: 'Alert settings',
            icon: const Icon(Icons.tune_rounded, color: AppColors.textPrimary),
            onPressed: () => showAlertPreferencesSheet(context),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          try {
            await IntelligenceService.scan();
          } catch (_) {}
          await p.refreshAlerts();
        },
        color: AppColors.primary,
        backgroundColor: AppColors.surface,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
              Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xxl + MediaQuery.of(context).padding.bottom),
          children: [
            Wrap(
              spacing: Spacing.sm,
              children: [
                for (final (k, label) in const [
                  (null, 'All'),
                  ('anomaly', 'Unusual spending'),
                  ('cash_flow', 'Cash flow'),
                  ('insight', 'Insights'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _kind == k,
                    onSelected: (_) => setState(() => _kind = k),
                    selectedColor: AppColors.primary.withOpacity(0.25),
                    backgroundColor: AppColors.surface,
                    showCheckmark: false,
                    labelStyle: AppText.caption.copyWith(
                        color: _kind == k ? AppColors.primaryLight : AppColors.textSecondary,
                        fontWeight: FontWeight.w600),
                    side: BorderSide(color: _kind == k ? AppColors.primary : AppColors.border),
                  ),
              ],
            ),
            Spacing.vMd,
            if (p.alertsError != null && p.alerts.isEmpty)
              InlineNotice(message: p.alertsError!, color: AppColors.error, onRetry: p.refreshAlerts)
            else if (alerts.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 60),
                child: Column(
                  children: [
                    Icon(Icons.verified_user_outlined, size: 48, color: AppColors.primary),
                    Spacing.vMd,
                    Text('Nothing unusual right now', style: AppText.title),
                    Spacing.vSm,
                    Text('Finora compares new spending with your own history and tells you when something stands out.',
                        style: AppText.caption, textAlign: TextAlign.center),
                  ],
                ),
              )
            else
              for (final a in alerts) ...[
                AlertCard(
                  alert: a,
                  onSeen: a.isNew ? () => _act(a, 'seen') : null,
                  onDismiss: () => _act(a, 'dismiss'),
                  onExpected: a.canMarkExpected ? () => _act(a, 'expected') : null,
                ),
                Spacing.vMd,
              ],
          ],
        ),
      ),
    );
  }
}

class AlertCard extends StatelessWidget {
  final FinancialAlert alert;
  final VoidCallback? onSeen;
  final VoidCallback onDismiss;
  final VoidCallback? onExpected;

  const AlertCard({super.key, required this.alert, this.onSeen, required this.onDismiss, this.onExpected});

  IconData get _icon => switch (alert.type) {
        'large_transaction' => Icons.receipt_long_outlined,
        'unusual_for_merchant' => Icons.storefront_outlined,
        'category_spike' => Icons.trending_up_rounded,
        'cash_shortage' || 'below_buffer' => Icons.account_balance_wallet_outlined,
        _ => Icons.lightbulb_outline_rounded,
      };

  String? get _evidence {
    final e = alert.evidence;
    final parts = <String>[];
    if (alert.multiple != null) parts.add('${alert.multiple!.toStringAsFixed(1)}× your usual');
    if (e['date'] != null) parts.add(formatShortDate(DateTime.tryParse(e['date'].toString())));
    if (e['category'] != null && alert.type != 'category_spike') parts.add(AppCategories.label(e['category'].toString()));
    if (alert.confidence != null) parts.add('${(alert.confidence! * 100).round()}% confidence');
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final color = severityColor(alert.severity);
    return GestureDetector(
      onTap: onSeen,
      child: IntelCard(
        color: color,
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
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
                      Row(
                        children: [
                          if (alert.isNew)
                            Container(
                              width: 8,
                              height: 8,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                            ),
                          Expanded(child: Text(alert.title, style: AppText.title.copyWith(fontSize: 15))),
                        ],
                      ),
                      Spacing.vXs,
                      Text(alert.message, style: AppText.caption.copyWith(color: AppColors.textPrimary)),
                      if (_evidence != null) ...[
                        Spacing.vXs,
                        Text(_evidence!, style: AppText.caption.copyWith(fontSize: 11)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            Spacing.vSm,
            Row(
              children: [
                ProvenanceChip(alert.kind == 'cash_flow' ? Provenance.forecast : Provenance.actual,
                    label: alert.kind == 'cash_flow' ? 'Forecast' : 'From your data'),
                const Spacer(),
                if (onExpected != null)
                  TextButton(
                    onPressed: onExpected,
                    style: TextButton.styleFrom(foregroundColor: AppColors.primaryLight),
                    child: const Text('This was expected'),
                  ),
                TextButton(
                  onPressed: onDismiss,
                  style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showAlertPreferencesSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
    builder: (_) => const _PreferencesSheet(),
  );
}

class _PreferencesSheet extends StatefulWidget {
  const _PreferencesSheet();

  @override
  State<_PreferencesSheet> createState() => _PreferencesSheetState();
}

class _PreferencesSheetState extends State<_PreferencesSheet> {
  AlertPreferences? _prefs;
  String _sensitivity = 'normal';
  final _min = TextEditingController();
  Set<String> _muted = {};
  String? _error;
  bool _saving = false;

  static const _spendCategories = [
    'food', 'groceries', 'shopping', 'transport', 'travel', 'bills', 'entertainment', 'health', 'education', 'other',
  ];

  @override
  void initState() {
    super.initState();
    IntelligenceService.getPreferences().then((p) {
      if (!mounted) return;
      setState(() {
        _prefs = p;
        _sensitivity = p.sensitivity;
        _min.text = p.minAmount.toStringAsFixed(0);
        _muted = p.mutedCategories.toSet();
      });
    }).catchError((e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : 'Could not load settings');
    });
  }

  @override
  void dispose() {
    _min.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final min = double.tryParse(_min.text.trim());
    if (min == null || min < 0) {
      AppSnackBar.warning(context, 'Enter a valid minimum amount');
      return;
    }
    setState(() => _saving = true);
    try {
      await IntelligenceService.updatePreferences({
        'sensitivity': _sensitivity,
        'min_amount': min,
        'muted_categories': _muted.toList(),
      });
      if (!mounted) return;
      Navigator.pop(context);
      AppSnackBar.success(context, 'Alert settings saved');
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, MediaQuery.of(context).viewInsets.bottom + Spacing.xl),
      child: _prefs == null
          ? SizedBox(
              height: 160,
              child: Center(
                child: _error != null
                    ? Text(_error!, style: AppText.caption)
                    : const CircularProgressIndicator(color: AppColors.primary),
              ),
            )
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Alert settings', style: AppText.h2),
                  Spacing.vLg,
                  const Text('Sensitivity', style: AppText.title),
                  const Text('Higher sensitivity flags smaller differences from your usual spending.',
                      style: AppText.caption),
                  Spacing.vSm,
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'low', label: Text('Low')),
                      ButtonSegment(value: 'normal', label: Text('Normal')),
                      ButtonSegment(value: 'high', label: Text('High')),
                    ],
                    selected: {_sensitivity},
                    onSelectionChanged: (s) => setState(() => _sensitivity = s.first),
                    showSelectedIcon: false,
                  ),
                  Spacing.vLg,
                  TextField(
                    controller: _min,
                    keyboardType: TextInputType.number,
                    style: AppText.body,
                    decoration: InputDecoration(
                      labelText: 'Ignore payments below (₹)',
                      labelStyle: AppText.caption,
                      filled: true,
                      fillColor: AppColors.elevated,
                      border: OutlineInputBorder(borderRadius: Radii.mdAll, borderSide: BorderSide.none),
                    ),
                  ),
                  Spacing.vLg,
                  const Text('Don\'t alert me about', style: AppText.title),
                  Spacing.vSm,
                  Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.xs,
                    children: [
                      for (final c in _spendCategories)
                        FilterChip(
                          label: Text(AppCategories.label(c)),
                          selected: _muted.contains(c),
                          onSelected: (v) => setState(() => v ? _muted.add(c) : _muted.remove(c)),
                          selectedColor: AppColors.warning.withOpacity(0.22),
                          backgroundColor: AppColors.elevated,
                          labelStyle: AppText.caption.copyWith(color: AppColors.textPrimary),
                          showCheckmark: false,
                        ),
                    ],
                  ),
                  if (_prefs!.expectedMerchants.isNotEmpty) ...[
                    Spacing.vMd,
                    Text('${_prefs!.expectedMerchants.length} merchant(s) marked as expected.',
                        style: AppText.caption),
                  ],
                  Spacing.vLg,
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.textOnPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
    );
  }
}
