class HealthScoreModel {
  final bool needsIncome;
  final bool needsTransactions;
  final double score;
  final String label;
  final String emoji;
  final String message;
  final Map<String, dynamic> breakdown;
  final List<String> improvementTips;
  final int subscriptionsFound;

  const HealthScoreModel({
    this.needsIncome = false,
    this.needsTransactions = false,
    required this.score,
    required this.label,
    required this.emoji,
    required this.message,
    required this.breakdown,
    required this.improvementTips,
    required this.subscriptionsFound,
  });

  factory HealthScoreModel.fromJson(Map<String, dynamic> json) {
    return HealthScoreModel(
      needsIncome: json['needs_income'] == true,
      needsTransactions: json['needs_transactions'] == true,
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
      label: json['label']?.toString() ?? 'Unknown',
      emoji: json['emoji']?.toString() ?? '❓',
      message: json['message']?.toString() ?? '',
      breakdown: Map<String, dynamic>.from(json['breakdown'] ?? {}),
      improvementTips: List<String>.from(json['improvement_tips'] ?? []),
      subscriptionsFound: (json['subscriptions_found'] as num?)?.toInt() ?? 0,
    );
  }

  String get scoreDisplay => '${score.toStringAsFixed(1)}/100';
  bool get isExcellent => score >= 80;
  bool get isGood => score >= 60 && score < 80;
  bool get isFair => score >= 40 && score < 60;
  bool get isPoor => score < 40;
}
