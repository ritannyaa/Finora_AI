class CategoryBudget {
  final String category;
  final double monthlyLimit;
  final double spent;
  final double remaining;
  final double percentageUsed;
  final double dailyIdeal;
  final double dailySafeLimit;
  final int daysLeft;
  final String status;
  final String statusEmoji;
  final String statusMessage;
  final bool isAiSuggested;

  const CategoryBudget({
    required this.category,
    required this.monthlyLimit,
    required this.spent,
    required this.remaining,
    required this.percentageUsed,
    required this.dailyIdeal,
    required this.dailySafeLimit,
    required this.daysLeft,
    required this.status,
    required this.statusEmoji,
    required this.statusMessage,
    this.isAiSuggested = false,
  });

  factory CategoryBudget.fromJson(Map<String, dynamic> json) {
    return CategoryBudget(
      category: json['category']?.toString() ?? '',
      monthlyLimit: (json['monthly_limit'] as num?)?.toDouble() ?? 0,
      spent: (json['spent'] as num?)?.toDouble() ?? 0,
      remaining: (json['remaining'] as num?)?.toDouble() ?? 0,
      percentageUsed: (json['percentage_used'] as num?)?.toDouble() ?? 0,
      dailyIdeal: (json['daily_ideal'] as num?)?.toDouble() ?? 0,
      dailySafeLimit: (json['daily_safe_limit'] as num?)?.toDouble() ?? 0,
      daysLeft: (json['days_left'] as num?)?.toInt() ?? 0,
      status: json['status']?.toString() ?? 'unknown',
      statusEmoji: json['status_emoji']?.toString() ?? '',
      statusMessage: json['status_message']?.toString() ?? '',
      isAiSuggested: json['is_ai_suggested'] == true,
    );
  }
}

class BudgetStatus {
  final bool hasBudget;
  final int month;
  final int year;
  final String monthName;
  final int currentDay;
  final int daysInMonth;
  final int daysLeft;
  final List<CategoryBudget> categories;
  final CategoryBudget? total;

  /// Income timing, fixed vs variable spend, upcoming bills, balance and
  /// safe-to-spend. Null when the server couldn't compute it.
  final CashFlow? cashFlow;

  const BudgetStatus({
    required this.hasBudget,
    required this.month,
    required this.year,
    required this.monthName,
    required this.currentDay,
    required this.daysInMonth,
    required this.daysLeft,
    required this.categories,
    this.total,
    this.cashFlow,
  });

  factory BudgetStatus.fromJson(Map<String, dynamic> json) {
    return BudgetStatus(
      hasBudget: json['has_budget'] == true,
      month: (json['month'] as num?)?.toInt() ?? 0,
      year: (json['year'] as num?)?.toInt() ?? 0,
      monthName: json['month_name']?.toString() ?? '',
      currentDay: (json['current_day'] as num?)?.toInt() ?? 0,
      daysInMonth: (json['days_in_month'] as num?)?.toInt() ?? 0,
      daysLeft: (json['days_left'] as num?)?.toInt() ?? 0,
      categories: (json['categories'] as List<dynamic>? ?? [])
          .map((e) => CategoryBudget.fromJson(e as Map<String, dynamic>))
          .toList(),
      total: json['total'] != null && json['total'] is Map
          ? CategoryBudget.fromJson({
              ...json['total'] as Map<String, dynamic>,
              'category': 'total',
            })
          : null,
      cashFlow: json['cash_flow'] is Map
          ? CashFlow.fromJson(Map<String, dynamic>.from(json['cash_flow'] as Map))
          : null,
    );
  }
}

double? _d(dynamic v) => (v as num?)?.toDouble();

class UpcomingBill {
  final String name;
  final String kind; // subscription | bill
  final double amount;
  final DateTime? dueDate;
  final String status; // upcoming | due

  const UpcomingBill({
    required this.name,
    required this.kind,
    required this.amount,
    this.dueDate,
    required this.status,
  });

  bool get isOverdue => status == 'due';

  factory UpcomingBill.fromJson(Map<String, dynamic> json) => UpcomingBill(
        name: json['name']?.toString() ?? '',
        kind: json['kind']?.toString() ?? 'subscription',
        amount: _d(json['amount']) ?? 0,
        dueDate: DateTime.tryParse(json['due_date']?.toString() ?? ''),
        status: json['status']?.toString() ?? 'upcoming',
      );
}

class CashFlow {
  /// 'balance' (from a known account balance), 'income' (from expected
  /// income) or null (not enough information — nothing is estimated).
  final String? basis;
  final String? message;
  final DateTime? periodEnd;
  final int daysRemaining;

  final double? expectedIncome;
  final double incomeReceived;
  final int? payDay;
  final String? payDaySource; // profile | detected
  final DateTime? nextIncomeDate;

  final double fixedPaid;
  final double fixedUpcoming;
  final double variableSpent;
  final List<UpcomingBill> upcomingBills;

  final double? balance;
  final DateTime? balanceAsOf;
  final String? balanceSource; // transactions | manual
  final bool balanceStale;

  final double emergencyBuffer;
  final bool bufferConfigured;

  final double? disposable;
  final double? safeDaily;
  final double shortfall;

  const CashFlow({
    this.basis,
    this.message,
    this.periodEnd,
    this.daysRemaining = 0,
    this.expectedIncome,
    this.incomeReceived = 0,
    this.payDay,
    this.payDaySource,
    this.nextIncomeDate,
    this.fixedPaid = 0,
    this.fixedUpcoming = 0,
    this.variableSpent = 0,
    this.upcomingBills = const [],
    this.balance,
    this.balanceAsOf,
    this.balanceSource,
    this.balanceStale = false,
    this.emergencyBuffer = 0,
    this.bufferConfigured = false,
    this.disposable,
    this.safeDaily,
    this.shortfall = 0,
  });

  bool get hasEstimate => basis != null && disposable != null;

  factory CashFlow.fromJson(Map<String, dynamic> json) {
    final income = json['income'] is Map ? Map<String, dynamic>.from(json['income'] as Map) : const {};
    final balance = json['balance'] is Map ? Map<String, dynamic>.from(json['balance'] as Map) : null;
    return CashFlow(
      basis: json['basis']?.toString(),
      message: json['message']?.toString(),
      periodEnd: DateTime.tryParse(json['period_end']?.toString() ?? ''),
      daysRemaining: (json['days_remaining'] as num?)?.toInt() ?? 0,
      expectedIncome: _d(income['expected_amount']),
      incomeReceived: _d(income['received_this_month']) ?? 0,
      payDay: (income['pay_day'] as num?)?.toInt(),
      payDaySource: income['pay_day_source']?.toString(),
      nextIncomeDate: DateTime.tryParse(income['next_income_date']?.toString() ?? ''),
      fixedPaid: _d(json['fixed_paid']) ?? 0,
      fixedUpcoming: _d(json['fixed_upcoming']) ?? 0,
      variableSpent: _d(json['variable_spent']) ?? 0,
      upcomingBills: (json['upcoming_bills'] as List? ?? [])
          .map((b) => UpcomingBill.fromJson(Map<String, dynamic>.from(b as Map)))
          .toList(),
      balance: balance == null ? null : _d(balance['amount']),
      balanceAsOf: balance == null ? null : DateTime.tryParse(balance['as_of']?.toString() ?? ''),
      balanceSource: balance?['source']?.toString(),
      balanceStale: balance?['stale'] == true,
      emergencyBuffer: _d(json['emergency_buffer']) ?? 0,
      bufferConfigured: json['buffer_configured'] == true,
      disposable: _d(json['disposable']),
      safeDaily: _d(json['safe_daily']),
      shortfall: _d(json['shortfall']) ?? 0,
    );
  }
}

class AIBudgetSuggestion {
  final Map<String, double> categories;
  final double savings;
  final double total;
  final String reasoning;
  final int tokensUsed;

  const AIBudgetSuggestion({
    required this.categories,
    required this.savings,
    required this.total,
    required this.reasoning,
    required this.tokensUsed,
  });

  factory AIBudgetSuggestion.fromJson(Map<String, dynamic> json) {
    final budget = json['budget'] as Map<String, dynamic>;
    final cats = budget['categories'] as Map<String, dynamic>;
    return AIBudgetSuggestion(
      categories: cats.map(
        (k, v) => MapEntry(k, (v as num).toDouble()),
      ),
      savings: (budget['savings'] as num?)?.toDouble() ?? 0,
      total: (budget['total'] as num?)?.toDouble() ?? 0,
      reasoning: budget['reasoning']?.toString() ?? '',
      tokensUsed: (json['tokens_used'] as num?)?.toInt() ?? 0,
    );
  }
}
