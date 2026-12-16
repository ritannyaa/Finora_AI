/// Tolerant JSON readers shared by the intelligence models: missing or
/// mistyped fields become null/defaults instead of crashing the screen.
double? jDouble(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

double jDoubleOr(dynamic v, [double fallback = 0]) => jDouble(v) ?? fallback;

int? jInt(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString());
}

String? jStr(dynamic v) => v?.toString();

DateTime? jDate(dynamic v) {
  if (v == null) return null;
  return DateTime.tryParse(v.toString());
}

Map<String, dynamic> jMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<T> jList<T>(dynamic v, T Function(Map<String, dynamic>) parse) {
  if (v is! List) return <T>[];
  return v.whereType<Map>().map((e) => parse(Map<String, dynamic>.from(e))).toList();
}

List<String> jStrings(dynamic v) =>
    v is List ? v.map((e) => e.toString()).toList() : <String>[];
