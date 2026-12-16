import 'package:flutter/material.dart';

/// One risk alert attached by the backend (`compute_alerts`).
class SubscriptionAlert {
  final String type;
  final String severity; // low | medium | high
  final String message;

  const SubscriptionAlert({required this.type, required this.severity, required this.message});

  factory SubscriptionAlert.fromJson(Map<String, dynamic> json) => SubscriptionAlert(
        type: json['type']?.toString() ?? '',
        severity: json['severity']?.toString() ?? 'low',
        message: json['message']?.toString() ?? '',
      );

  String get label {
    switch (type) {
      case 'failed_payment': return 'Payment failed';
      case 'missed_payment': return 'Missed payment';
      case 'price_increase': return 'Price up';
      case 'trial': return 'Trial';
      case 'trial_converted': return 'Trial ended';
      case 'upcoming_charge': return 'Due soon';
      case 'needs_confirmation': return 'Unconfirmed';
      default: return type;
    }
  }
}

class SubscriptionModel {
  final String id;
  final String merchant;
  final double estimatedAmount;
  final int occurrences;
  final String intervalType;
  final String? firstSeen;
  final String? lastSeen;
  final String? nextExpectedDate;
  final String? aiVerdict;
  final String? aiReasoning;
  final bool isCancelled;
  final String? cancelledAt;
  // Detection quality + user decision (migration 002). Older rows have
  // no values; the defaults keep them behaving as before.
  final String kind; // subscription | bill
  final String userStatus; // detected | confirmed | dismissed
  final double? confidence;
  final String paymentStatus; // ok | missed | failed | trial
  final double? previousAmount;
  final String? priceChangedAt;
  final double? monthlyAmount;
  final bool countsAsCommitment;
  final List<SubscriptionAlert> alerts;

  const SubscriptionModel({
    required this.id,
    required this.merchant,
    required this.estimatedAmount,
    required this.occurrences,
    required this.intervalType,
    this.firstSeen,
    this.lastSeen,
    this.nextExpectedDate,
    this.aiVerdict,
    this.aiReasoning,
    this.isCancelled = false,
    this.cancelledAt,
    this.kind = 'subscription',
    this.userStatus = 'detected',
    this.confidence,
    this.paymentStatus = 'ok',
    this.previousAmount,
    this.priceChangedAt,
    this.monthlyAmount,
    this.countsAsCommitment = true,
    this.alerts = const [],
  });

  factory SubscriptionModel.fromJson(Map<String, dynamic> json) {
    return SubscriptionModel(
      id: json['id']?.toString() ?? '',
      merchant: json['merchant']?.toString() ?? '',
      estimatedAmount: (json['estimated_amount'] as num?)?.toDouble() ?? 0,
      occurrences: (json['occurrences'] as num?)?.toInt() ?? 0,
      intervalType: json['interval_type']?.toString() ?? 'irregular',
      firstSeen: json['first_seen']?.toString(),
      lastSeen: json['last_seen']?.toString(),
      nextExpectedDate: json['next_expected_date']?.toString(),
      aiVerdict: json['ai_verdict']?.toString(),
      aiReasoning: json['ai_reasoning']?.toString(),
      isCancelled: json['is_cancelled'] == true,
      cancelledAt: json['cancelled_at']?.toString(),
      kind: json['kind']?.toString() ?? 'subscription',
      userStatus: json['user_status']?.toString() ?? 'detected',
      confidence: (json['confidence'] as num?)?.toDouble(),
      paymentStatus: json['payment_status']?.toString() ?? 'ok',
      previousAmount: (json['previous_amount'] as num?)?.toDouble(),
      priceChangedAt: json['price_changed_at']?.toString(),
      monthlyAmount: (json['monthly_amount'] as num?)?.toDouble(),
      countsAsCommitment: json['counts_as_commitment'] != false,
      alerts: (json['alerts'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SubscriptionAlert.fromJson)
          .toList(),
    );
  }

  String get displayName =>
      merchant.isEmpty ? 'Unknown' : merchant[0].toUpperCase() + merchant.substring(1);

  IconData get icon {
    final m = merchant.toLowerCase();
    if (m.contains('netflix')) return Icons.movie_outlined;
    if (m.contains('spotify')) return Icons.music_note;
    if (m.contains('hotstar') || m.contains('prime')) return Icons.tv;
    if (m.contains('youtube')) return Icons.smart_display;
    if (m.contains('gym')) return Icons.fitness_center;
    if (m.contains('uber') || m.contains('ola')) return Icons.directions_car;
    if (m.contains('swiggy') || m.contains('zomato')) return Icons.restaurant;
    if (m.contains('amazon')) return Icons.local_shipping;
    if (m.contains('flipkart')) return Icons.shopping_bag;
    return Icons.autorenew;
  }

  bool get isBill => kind == 'bill';
  bool get isConfirmed => userStatus == 'confirmed';
  bool get isDismissed => userStatus == 'dismissed';

  /// The user still has to say whether this is real.
  bool get needsConfirmation =>
      !isCancelled && alerts.any((a) => a.type == 'needs_confirmation');

  /// Alerts other than the confirmation prompt (shown as chips).
  List<SubscriptionAlert> get riskAlerts =>
      alerts.where((a) => a.type != 'needs_confirmation').toList();

  String get confidenceLabel {
    if (isDismissed) return 'Hidden';
    if (isConfirmed) return 'Confirmed';
    final c = confidence;
    if (c == null) return 'Detected';
    if (c >= 0.85) return 'High confidence';
    if (c >= 0.7) return 'Likely';
    return 'Possible';
  }

  String get intervalLabel {
    switch (intervalType) {
      case 'weekly': return 'Weekly';
      case 'monthly': return 'Monthly';
      case 'quarterly': return 'Quarterly';
      case 'yearly': return 'Yearly';
      default: return 'Irregular';
    }
  }

  double get monthlyEquivalent {
    if (monthlyAmount != null) return monthlyAmount!;
    switch (intervalType) {
      case 'weekly': return estimatedAmount * 52 / 12;
      case 'quarterly': return estimatedAmount / 3;
      case 'yearly': return estimatedAmount / 12;
      default: return estimatedAmount;
    }
  }
}

class SubscriptionSavings {
  final double monthlyActive;
  final double monthlyCancelled;
  final double annualActive;
  final double annualSavings;
  final int totalActive;
  final int totalCancelled;
  final int needsConfirmation;
  final double monthlyUnconfirmed;
  final int alerts;

  const SubscriptionSavings({
    this.monthlyActive = 0,
    this.monthlyCancelled = 0,
    this.annualActive = 0,
    this.annualSavings = 0,
    this.totalActive = 0,
    this.totalCancelled = 0,
    this.needsConfirmation = 0,
    this.monthlyUnconfirmed = 0,
    this.alerts = 0,
  });

  factory SubscriptionSavings.fromJson(Map<String, dynamic> json) {
    return SubscriptionSavings(
      monthlyActive: (json['monthly_active'] as num?)?.toDouble() ?? 0,
      monthlyCancelled: (json['monthly_cancelled'] as num?)?.toDouble() ?? 0,
      annualActive: (json['annual_active'] as num?)?.toDouble() ?? 0,
      annualSavings: (json['annual_savings'] as num?)?.toDouble() ?? 0,
      totalActive: (json['total_active'] as num?)?.toInt() ?? 0,
      totalCancelled: (json['total_cancelled'] as num?)?.toInt() ?? 0,
      needsConfirmation: (json['needs_confirmation'] as num?)?.toInt() ?? 0,
      monthlyUnconfirmed: (json['monthly_unconfirmed'] as num?)?.toDouble() ?? 0,
      alerts: (json['alerts'] as num?)?.toInt() ?? 0,
    );
  }
}
