import 'intelligence_json.dart';

/// One day of the forecast. Day 0 is today's ACTUAL balance (or the
/// baseline in net-change mode); every later day is a PREDICTION.
class ForecastPoint {
  final DateTime date;
  final double expected;
  final double low;
  final double high;
  final String kind; // actual | baseline | predicted
  final List<ForecastEvent> events;

  ForecastPoint({
    required this.date,
    required this.expected,
    required this.low,
    required this.high,
    required this.kind,
    required this.events,
  });

  bool get isPredicted => kind == 'predicted';

  factory ForecastPoint.fromJson(Map<String, dynamic> j) => ForecastPoint(
        date: jDate(j['date']) ?? DateTime.now(),
        expected: jDoubleOr(j['expected']),
        low: jDoubleOr(j['low']),
        high: jDoubleOr(j['high']),
        kind: jStr(j['kind']) ?? 'predicted',
        events: jList(j['events'], ForecastEvent.fromJson),
      );
}

class ForecastEvent {
  final String label;
  final double amount;
  final bool isCredit;
  final String kind; // predicted | hypothetical
  final DateTime? date;

  ForecastEvent({
    required this.label,
    required this.amount,
    required this.isCredit,
    required this.kind,
    this.date,
  });

  factory ForecastEvent.fromJson(Map<String, dynamic> j) => ForecastEvent(
        label: jStr(j['label']) ?? 'Payment',
        amount: jDoubleOr(j['amount']),
        isCredit: j['direction'] == 'credit',
        kind: jStr(j['kind']) ?? 'predicted',
        date: jDate(j['date']),
      );
}

class UpcomingBill {
  final String name;
  final double amount;
  final DateTime? dueDate;
  final String status; // upcoming | due

  UpcomingBill({required this.name, required this.amount, this.dueDate, required this.status});

  factory UpcomingBill.fromJson(Map<String, dynamic> j) => UpcomingBill(
        name: jStr(j['name']) ?? 'Bill',
        amount: jDoubleOr(j['amount']),
        dueDate: jDate(j['due_date'] ?? j['date']),
        status: jStr(j['status']) ?? 'upcoming',
      );
}

class CashFlowForecast {
  final String mode; // balance | net_change
  final String confidence; // high | medium | low
  final bool insufficientHistory;
  final int historyDays;
  final double? startingBalance;
  final DateTime? balanceAsOf;
  final bool balanceStale;
  final DateTime? nextIncomeDate;
  final double? expectedIncome;
  final double dailySpending;
  final List<ForecastPoint> points;
  final double? beforePayday;
  final DateTime? beforePaydayDate;
  final double? lowestBalance;
  final DateTime? lowestDate;
  final DateTime? shortageDate;
  final DateTime? belowBufferDate;
  final DateTime? possibleShortageDate;
  final double emergencyBuffer;
  final List<UpcomingBill> billsAtRisk;
  final List<UpcomingBill> upcomingBills;
  final double totalBills;
  final double totalIncome;
  final double totalEverydaySpending;
  final double endExpected;
  final String status; // ok | at_risk | below_buffer | shortage | unknown_balance
  final String message;
  final List<String> assumptions;

  CashFlowForecast({
    required this.mode,
    required this.confidence,
    required this.insufficientHistory,
    required this.historyDays,
    this.startingBalance,
    this.balanceAsOf,
    required this.balanceStale,
    this.nextIncomeDate,
    this.expectedIncome,
    required this.dailySpending,
    required this.points,
    this.beforePayday,
    this.beforePaydayDate,
    this.lowestBalance,
    this.lowestDate,
    this.shortageDate,
    this.belowBufferDate,
    this.possibleShortageDate,
    required this.emergencyBuffer,
    required this.billsAtRisk,
    required this.upcomingBills,
    required this.totalBills,
    required this.totalIncome,
    required this.totalEverydaySpending,
    required this.endExpected,
    required this.status,
    required this.message,
    required this.assumptions,
  });

  bool get hasBalance => mode == 'balance';
  bool get isWarning => status == 'shortage' || status == 'below_buffer';

  factory CashFlowForecast.fromJson(Map<String, dynamic> j) {
    final start = jMap(j['starting_balance']);
    final income = jMap(j['income']);
    final payday = jMap(j['before_payday']);
    final lowest = jMap(j['lowest_point']);
    final shortage = jMap(j['shortage']);
    final totals = jMap(j['totals']);
    return CashFlowForecast(
      mode: jStr(j['mode']) ?? 'net_change',
      confidence: jStr(j['confidence']) ?? 'low',
      insufficientHistory: j['insufficient_history'] == true,
      historyDays: jInt(j['history_days']) ?? 0,
      startingBalance: jDouble(start['amount']),
      balanceAsOf: jDate(start['as_of']),
      balanceStale: start['stale'] == true,
      nextIncomeDate: jDate(income['next_date']),
      expectedIncome: jDouble(income['expected_amount']),
      dailySpending: jDoubleOr(jMap(j['spending_model'])['daily_expected']),
      points: jList(j['points'], ForecastPoint.fromJson),
      beforePayday: jDouble(payday['expected']),
      beforePaydayDate: jDate(payday['date']),
      lowestBalance: jDouble(lowest['expected']),
      lowestDate: jDate(lowest['date']),
      shortageDate: jDate(shortage['date']),
      belowBufferDate: jDate(shortage['below_buffer_date']),
      possibleShortageDate: jDate(shortage['possible_date']),
      emergencyBuffer: jDoubleOr(shortage['emergency_buffer']),
      billsAtRisk: jList(shortage['bills_at_risk'], UpcomingBill.fromJson),
      upcomingBills: jList(j['upcoming_bills'], UpcomingBill.fromJson),
      totalBills: jDoubleOr(totals['bills']),
      totalIncome: jDoubleOr(totals['income']),
      totalEverydaySpending: jDoubleOr(totals['everyday_spending']),
      endExpected: jDoubleOr(jMap(j['end_balance'])['expected']),
      status: jStr(j['status']) ?? 'unknown_balance',
      message: jStr(j['message']) ?? '',
      assumptions: jStrings(j['assumptions']),
    );
  }
}
