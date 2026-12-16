import 'intelligence_json.dart';

class FinancialAlert {
  final String id;
  final String kind; // anomaly | cash_flow | goal | insight
  final String type;
  final String severity; // low | medium | high
  final double? confidence;
  final String title;
  final String message;
  final Map<String, dynamic> evidence;
  final String status; // new | seen | dismissed | expected
  final DateTime? createdAt;
  final String? transactionId;

  FinancialAlert({
    required this.id,
    required this.kind,
    required this.type,
    required this.severity,
    this.confidence,
    required this.title,
    required this.message,
    required this.evidence,
    required this.status,
    this.createdAt,
    this.transactionId,
  });

  bool get isNew => status == 'new';
  bool get canMarkExpected => kind == 'anomaly' && evidence['merchant_key'] != null;
  double? get multiple => jDouble(evidence['multiple'] ?? evidence['ratio']);

  factory FinancialAlert.fromJson(Map<String, dynamic> j) => FinancialAlert(
        id: jStr(j['id']) ?? '',
        kind: jStr(j['kind']) ?? 'anomaly',
        type: jStr(j['type']) ?? '',
        severity: jStr(j['severity']) ?? 'low',
        confidence: jDouble(j['confidence']),
        title: jStr(j['title']) ?? '',
        message: jStr(j['message']) ?? '',
        evidence: jMap(j['evidence']),
        status: jStr(j['status']) ?? 'new',
        createdAt: jDate(j['created_at']),
        transactionId: jStr(j['transaction_id']),
      );
}

class AlertPreferences {
  final String sensitivity; // low | normal | high
  final double minAmount;
  final List<String> mutedTypes;
  final List<String> mutedCategories;
  final List<String> expectedMerchants;

  AlertPreferences({
    required this.sensitivity,
    required this.minAmount,
    required this.mutedTypes,
    required this.mutedCategories,
    required this.expectedMerchants,
  });

  factory AlertPreferences.fromJson(Map<String, dynamic> j) => AlertPreferences(
        sensitivity: jStr(j['sensitivity']) ?? 'normal',
        minAmount: jDoubleOr(j['min_amount'], 1000),
        mutedTypes: jStrings(j['muted_types']),
        mutedCategories: jStrings(j['muted_categories']),
        expectedMerchants: jStrings(j['expected_merchants']),
      );
}
