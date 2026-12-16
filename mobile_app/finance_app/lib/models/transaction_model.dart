class TransactionModel {
  final String id;
  final String rawText;
  final String source;
  final String timestamp;
  final String transactionDate;
  final bool processed;
  final String? fingerprint;
  final double? amount;
  final String? category;

  /// 'debit' (money out) or 'credit' (money in). Rows saved before the
  /// pipeline migration are all debits.
  final String direction;
  final String? merchantKey;

  /// user | alias | cache | keyword | ai | rule | pending
  final String? categorySource;
  final double? categoryConfidence;

  /// Counterparty text exactly as the bank wrote it (rawText is the
  /// normalized display name).
  final String? merchantRaw;

  /// How the merchant was identified and how sure we are (0..1).
  final String? merchantMatchMethod;
  final double? merchantConfidence;

  /// Review inbox: null (nothing to review) | pending | confirmed |
  /// dismissed | corrected, and why it was flagged.
  final String? reviewStatus;
  final List<String> reviewReasons;
  final Map<String, dynamic>? reviewDetails;
  final String? duplicateOf;
  final String? refundOf;
  final bool isRefund;

  const TransactionModel({
    required this.id,
    required this.rawText,
    required this.source,
    required this.timestamp,
    required this.transactionDate,
    required this.processed,
    this.fingerprint,
    this.amount,
    this.category,
    this.direction = 'debit',
    this.merchantKey,
    this.categorySource,
    this.categoryConfidence,
    this.merchantRaw,
    this.merchantMatchMethod,
    this.merchantConfidence,
    this.reviewStatus,
    this.reviewReasons = const [],
    this.reviewDetails,
    this.duplicateOf,
    this.refundOf,
    this.isRefund = false,
  });

  bool get isCredit => direction == 'credit';

  /// Flagged for review and not yet resolved. Rows imported before the
  /// review inbox existed fall back to the old low-confidence rule.
  bool get needsReview {
    if (reviewStatus != null) return reviewStatus == 'pending';
    return categorySource == 'pending' || (categoryConfidence ?? 1) < 0.5;
  }

  bool get isPossibleDuplicate =>
      needsReview && reviewReasons.contains('possible_duplicate') && duplicateOf != null;

  TransactionModel copyWith({
    String? category,
    String? categorySource,
    String? rawText,
    String? reviewStatus,
    List<String>? reviewReasons,
  }) {
    return TransactionModel(
      id: id,
      rawText: rawText ?? this.rawText,
      source: source,
      timestamp: timestamp,
      transactionDate: transactionDate,
      processed: processed,
      fingerprint: fingerprint,
      amount: amount,
      category: category ?? this.category,
      direction: direction,
      merchantKey: merchantKey,
      categorySource: categorySource ?? this.categorySource,
      categoryConfidence:
          categorySource == 'user' ? 1.0 : categoryConfidence,
      merchantRaw: merchantRaw,
      merchantMatchMethod: merchantMatchMethod,
      merchantConfidence: merchantConfidence,
      reviewStatus: reviewStatus ?? this.reviewStatus,
      reviewReasons: reviewReasons ?? this.reviewReasons,
      reviewDetails: reviewDetails,
      duplicateOf: duplicateOf,
      refundOf: refundOf,
      isRefund: isRefund,
    );
  }

  factory TransactionModel.fromJson(Map<String, dynamic> json) {
    return TransactionModel(
      id: json['id']?.toString() ?? '',
      rawText: json['raw_text']?.toString() ?? '',
      source: json['source']?.toString() ?? '',
      timestamp: json['timestamp']?.toString() ?? '',
      transactionDate: json['transaction_date']?.toString() ?? '',
      processed: json['processed'] == true,
      fingerprint: json['fingerprint']?.toString(),
      amount: (json['amount'] as num?)?.toDouble(),
      category: json['category']?.toString(),
      direction: json['direction']?.toString() ?? 'debit',
      merchantKey: json['merchant_key']?.toString(),
      categorySource: json['category_source']?.toString(),
      categoryConfidence: (json['category_confidence'] as num?)?.toDouble(),
      merchantRaw: json['merchant_raw']?.toString(),
      merchantMatchMethod: json['merchant_match_method']?.toString(),
      merchantConfidence: (json['merchant_confidence'] as num?)?.toDouble(),
      reviewStatus: json['review_status']?.toString(),
      reviewReasons: (json['review_reasons'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      reviewDetails: json['review_details'] is Map
          ? Map<String, dynamic>.from(json['review_details'] as Map)
          : null,
      duplicateOf: json['duplicate_of']?.toString(),
      refundOf: json['refund_of']?.toString(),
      isRefund: json['is_refund'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'raw_text': rawText,
      'source': source,
      'timestamp': timestamp,
      'transaction_date': transactionDate,
      'processed': processed,
      'fingerprint': fingerprint,
      'amount': amount,
      'category': category,
      'direction': direction,
      'merchant_key': merchantKey,
      'category_source': categorySource,
      'category_confidence': categoryConfidence,
      'merchant_raw': merchantRaw,
      'merchant_match_method': merchantMatchMethod,
      'merchant_confidence': merchantConfidence,
      'review_status': reviewStatus,
      'review_reasons': reviewReasons,
      'review_details': reviewDetails,
      'duplicate_of': duplicateOf,
      'refund_of': refundOf,
      'is_refund': isRefund,
    };
  }

  String get formattedDate {
    try {
      return transactionDate.substring(0, 10);
    } catch (_) {
      return transactionDate;
    }
  }

  /// "Today" / "Yesterday" / the raw date — for compact activity rows.
  String get relativeDate {
    final parsed = DateTime.tryParse(transactionDate);
    if (parsed == null) return formattedDate;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(parsed.year, parsed.month, parsed.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return formattedDate;
  }

  /// Credits are shown with a leading '+'.
  String get formattedAmount => amount != null
      ? '${isCredit ? '+' : ''}₹${amount!.toStringAsFixed(0)}'
      : '';

  String get displayName {
    if (rawText.isEmpty) return 'Unknown';
    return rawText[0].toUpperCase() + rawText.substring(1);
  }

  @override
  String toString() =>
      'Transaction(id: $id, merchant: $rawText, date: $formattedDate)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransactionModel &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}
