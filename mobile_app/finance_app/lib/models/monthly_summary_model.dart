class TopMerchant {
  final String name;
  final double amount;

  const TopMerchant({required this.name, required this.amount});

  factory TopMerchant.fromJson(Map<String, dynamic> json) {
    return TopMerchant(
      name: json['name']?.toString() ?? '',
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
    );
  }
}

class MonthlySummaryModel {
  final double totalSpent;
  final int transactionCount;
  final double dailyAverage;
  final TopMerchant? topMerchant;

  const MonthlySummaryModel({
    required this.totalSpent,
    required this.transactionCount,
    required this.dailyAverage,
    this.topMerchant,
  });

  factory MonthlySummaryModel.fromJson(Map<String, dynamic> json) {
    return MonthlySummaryModel(
      totalSpent: (json['total_spent'] as num?)?.toDouble() ?? 0,
      transactionCount: (json['transaction_count'] as num?)?.toInt() ?? 0,
      dailyAverage: (json['daily_average'] as num?)?.toDouble() ?? 0,
      topMerchant: json['top_merchant'] != null
          ? TopMerchant.fromJson(json['top_merchant'] as Map<String, dynamic>)
          : null,
    );
  }
}
