import 'package:flutter/material.dart';

/// Round-up interval rules — mirrors RoundUpService on the backend.
/// A spend is rounded up to the next multiple of the interval:
/// ₹123 at ₹50 → ₹150 (saves ₹27); exact multiples save nothing.
class RoundUpInterval {
  static const List<int> presets = [10, 50, 100];
  static const int min = 5;
  static const int max = 1000;

  static bool isValid(int? level) => level != null && level >= min && level <= max;
  static bool isPreset(int level) => presets.contains(level);

  /// What rounding `amount` up to the next multiple of `level` sets aside.
  static double saved(double amount, int level) {
    if (!isValid(level) || amount <= 0) return 0;
    final paise = (amount * 100).round();
    final step = level * 100;
    final rounded = ((paise + step - 1) ~/ step) * step;
    return (rounded - paise) / 100;
  }
}

class SavingsGoal {
  final String id;
  final String name;
  final String icon;
  final double target;
  final double current;
  final double remaining;
  final double progressPercent;
  final int roundupLevel;
  final String? targetDate;
  final int? estimatedMonthsToComplete;
  final String? savingsUpiId;
  final String savingsUpiName;

  const SavingsGoal({
    required this.id,
    required this.name,
    required this.icon,
    required this.target,
    required this.current,
    required this.remaining,
    required this.progressPercent,
    required this.roundupLevel,
    this.targetDate,
    this.estimatedMonthsToComplete,
    this.savingsUpiId,
    this.savingsUpiName = 'My Savings',
  });

  factory SavingsGoal.fromJson(Map<String, dynamic> json) {
    return SavingsGoal(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'My Goal',
      icon: json['icon']?.toString() ?? '🎯',
      target: (json['target'] as num?)?.toDouble() ?? 0,
      current: (json['current'] as num?)?.toDouble() ?? 0,
      remaining: (json['remaining'] as num?)?.toDouble() ?? 0,
      progressPercent: (json['progress_percent'] as num?)?.toDouble() ?? 0,
      roundupLevel: (json['roundup_level'] as num?)?.toInt() ?? 10,
      targetDate: json['target_date']?.toString(),
      estimatedMonthsToComplete: (json['estimated_months_to_complete'] as num?)?.toInt(),
      savingsUpiId: json['savings_upi_id']?.toString(),
      savingsUpiName: json['savings_upi_name']?.toString() ?? 'My Savings',
    );
  }
}

/// Round-up safety settings. Null amounts mean "no limit".
class SavingsSettings {
  final bool isPaused;
  final double? minTransferAmount;
  final double? maxMonthlyRoundup;
  final double? lowBalanceThreshold;
  final bool reminderEnabled;
  final int? reminderWeekday; // 0 = Monday … 6 = Sunday

  const SavingsSettings({
    this.isPaused = false,
    this.minTransferAmount,
    this.maxMonthlyRoundup,
    this.lowBalanceThreshold,
    this.reminderEnabled = false,
    this.reminderWeekday,
  });

  factory SavingsSettings.fromJson(Map<String, dynamic> json) => SavingsSettings(
        isPaused: json['is_paused'] == true,
        minTransferAmount: (json['min_transfer_amount'] as num?)?.toDouble(),
        maxMonthlyRoundup: (json['max_monthly_roundup'] as num?)?.toDouble(),
        lowBalanceThreshold: (json['low_balance_threshold'] as num?)?.toDouble(),
        reminderEnabled: json['reminder_enabled'] == true,
        reminderWeekday: (json['reminder_weekday'] as num?)?.toInt(),
      );
}

/// A UPI transfer of round-ups into the savings account. Goal progress
/// only moves once a transfer is confirmed.
class SavingsTransfer {
  final String id;
  final double amount;
  final String status; // pending | confirmed | cancelled
  final String? createdAt;

  const SavingsTransfer({
    required this.id,
    required this.amount,
    required this.status,
    this.createdAt,
  });

  factory SavingsTransfer.fromJson(Map<String, dynamic> json) => SavingsTransfer(
        id: json['id']?.toString() ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        status: json['status']?.toString() ?? 'pending',
        createdAt: json['created_at']?.toString(),
      );
}

/// Outcome of asking the backend to start a transfer.
class TransferStart {
  final SavingsTransfer? transfer;
  final String? code; // below_minimum | low_balance | nothing_to_transfer | …
  final String? message;
  final String? balanceCheck; // ok | stale | unknown | not_configured

  const TransferStart({this.transfer, this.code, this.message, this.balanceCheck});

  bool get ok => transfer != null;
}

class SavingsPeriodStats {
  final double totalSaved;
  final int roundupCount;
  final double avgPerRoundup;
  final double? capRemaining;

  const SavingsPeriodStats({
    required this.totalSaved,
    required this.roundupCount,
    this.avgPerRoundup = 0,
    this.capRemaining,
  });

  factory SavingsPeriodStats.fromJson(Map<String, dynamic> json) {
    return SavingsPeriodStats(
      totalSaved: (json['total_saved'] as num?)?.toDouble() ?? 0,
      roundupCount: (json['roundup_count'] as num?)?.toInt() ?? 0,
      avgPerRoundup: (json['avg_per_roundup'] as num?)?.toDouble() ?? 0,
      capRemaining: (json['cap_remaining'] as num?)?.toDouble(),
    );
  }
}

class SavingsSummary {
  final bool hasGoal;
  final SavingsGoal? goal;
  final SavingsPeriodStats thisMonth;
  final SavingsPeriodStats allTime;
  final double pendingTransfer;
  final double alreadyTransferred;
  final SavingsSettings settings;
  final SavingsTransfer? openTransfer;
  final bool transferReady;

  const SavingsSummary({
    required this.hasGoal,
    this.goal,
    this.thisMonth = const SavingsPeriodStats(totalSaved: 0, roundupCount: 0),
    this.allTime = const SavingsPeriodStats(totalSaved: 0, roundupCount: 0),
    this.pendingTransfer = 0,
    this.alreadyTransferred = 0,
    this.settings = const SavingsSettings(),
    this.openTransfer,
    this.transferReady = false,
  });

  bool get isPaused => settings.isPaused;

  /// Round-ups not yet reserved by any transfer.
  double get unsentAmount =>
      (pendingTransfer - (openTransfer?.amount ?? 0)).clamp(0, double.infinity).toDouble();

  factory SavingsSummary.fromJson(Map<String, dynamic> json) {
    return SavingsSummary(
      hasGoal: json['has_goal'] == true,
      goal: json['goal'] != null
          ? SavingsGoal.fromJson(json['goal'] as Map<String, dynamic>)
          : null,
      thisMonth: json['this_month'] != null
          ? SavingsPeriodStats.fromJson(json['this_month'] as Map<String, dynamic>)
          : const SavingsPeriodStats(totalSaved: 0, roundupCount: 0),
      allTime: json['all_time'] != null
          ? SavingsPeriodStats.fromJson(json['all_time'] as Map<String, dynamic>)
          : const SavingsPeriodStats(totalSaved: 0, roundupCount: 0),
      pendingTransfer: (json['pending_transfer'] as num?)?.toDouble() ?? 0,
      alreadyTransferred: (json['already_transferred'] as num?)?.toDouble() ?? 0,
      settings: json['settings'] is Map<String, dynamic>
          ? SavingsSettings.fromJson(json['settings'] as Map<String, dynamic>)
          : const SavingsSettings(),
      openTransfer: json['open_transfer'] is Map<String, dynamic>
          ? SavingsTransfer.fromJson(json['open_transfer'] as Map<String, dynamic>)
          : null,
      // Older servers don't send it: anything pending can be transferred.
      transferReady: json.containsKey('transfer_ready')
          ? json['transfer_ready'] == true
          : ((json['pending_transfer'] as num?)?.toDouble() ?? 0) > 0,
    );
  }
}

class RoundUp {
  final String id;
  final double originalAmount;
  final double roundedAmount;
  final double roundupSaved;
  final String? merchant;
  final String createdAt;
  final String status; // saved | skipped
  final String? skipReason;
  final String? transactionDate;

  const RoundUp({
    required this.id,
    required this.originalAmount,
    required this.roundedAmount,
    required this.roundupSaved,
    this.merchant,
    required this.createdAt,
    this.status = 'saved',
    this.skipReason,
    this.transactionDate,
  });

  bool get isSkipped => status == 'skipped';

  /// When the purchase happened (falls back to when it was recorded).
  DateTime? get date => DateTime.tryParse(transactionDate ?? '') ?? DateTime.tryParse(createdAt);

  String? get skipLabel {
    switch (skipReason) {
      case 'paused': return 'Skipped · paused';
      case 'monthly_cap': return 'Skipped · monthly limit';
      case 'exact_amount': return 'No round-up · exact amount';
      case 'partially_capped': return 'Trimmed · monthly limit';
      case 'refunded': return 'Reversed · refunded';
      default: return isSkipped ? 'Skipped' : null;
    }
  }

  factory RoundUp.fromJson(Map<String, dynamic> json) {
    return RoundUp(
      id: json['id']?.toString() ?? '',
      originalAmount: (json['original_amount'] as num?)?.toDouble() ?? 0,
      roundedAmount: (json['rounded_amount'] as num?)?.toDouble() ?? 0,
      roundupSaved: (json['roundup_saved'] as num?)?.toDouble() ?? 0,
      merchant: json['merchant']?.toString(),
      createdAt: json['created_at']?.toString() ?? '',
      status: json['status']?.toString() ?? 'saved',
      skipReason: json['skip_reason']?.toString(),
      transactionDate: json['transaction_date']?.toString(),
    );
  }

  String get displayMerchant {
    if (merchant == null || merchant!.isEmpty) return 'Purchase';
    return merchant![0].toUpperCase() + merchant!.substring(1);
  }

  IconData get icon {
    final m = (merchant ?? '').toLowerCase();
    if (m.contains('netflix')) return Icons.movie_outlined;
    if (m.contains('spotify')) return Icons.music_note;
    if (m.contains('hotstar')) return Icons.tv;
    if (m.contains('gym')) return Icons.fitness_center;
    if (m.contains('uber') || m.contains('ola')) return Icons.directions_car;
    if (m.contains('coffee') || m.contains('starbucks')) return Icons.local_cafe;
    if (m.contains('food') || m.contains('swiggy') || m.contains('zomato')) return Icons.restaurant;
    if (m.contains('amazon') || m.contains('flipkart')) return Icons.shopping_bag;
    return Icons.credit_card;
  }
}
