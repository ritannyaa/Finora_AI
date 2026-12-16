class UserModel {
  final String id;
  final String? email;
  final String? fullName;
  final String? phone;
  final double monthlyIncome;
  final String? lifestyle;
  final String? locationType;
  final List<String> goals;
  final bool onboardingCompleted;
  final DateTime? createdAt;

  const UserModel({
    required this.id,
    this.email,
    this.fullName,
    this.phone,
    this.monthlyIncome = 0,
    this.lifestyle,
    this.locationType,
    this.goals = const [],
    this.onboardingCompleted = false,
    this.createdAt,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id']?.toString() ?? '',
      email: json['email']?.toString(),
      fullName: json['full_name']?.toString(),
      phone: json['phone']?.toString(),
      monthlyIncome: (json['monthly_income'] as num?)?.toDouble() ?? 0,
      lifestyle: json['lifestyle']?.toString(),
      locationType: json['location_type']?.toString(),
      goals: List<String>.from(json['goals'] ?? []),
      onboardingCompleted: json['onboarding_completed'] == true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'full_name': fullName,
      'phone': phone,
      'monthly_income': monthlyIncome,
      'lifestyle': lifestyle,
      'location_type': locationType,
      'goals': goals,
      'onboarding_completed': onboardingCompleted,
    };
  }

  String get displayName {
    if (fullName != null && fullName!.isNotEmpty) return fullName!;
    if (email != null) return email!.split('@').first;
    return 'User';
  }

  UserModel copyWith({
    String? fullName,
    double? monthlyIncome,
    String? lifestyle,
    String? locationType,
    List<String>? goals,
    bool? onboardingCompleted,
  }) {
    return UserModel(
      id: id,
      email: email,
      fullName: fullName ?? this.fullName,
      phone: phone,
      monthlyIncome: monthlyIncome ?? this.monthlyIncome,
      lifestyle: lifestyle ?? this.lifestyle,
      locationType: locationType ?? this.locationType,
      goals: goals ?? this.goals,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      createdAt: createdAt,
    );
  }
}
