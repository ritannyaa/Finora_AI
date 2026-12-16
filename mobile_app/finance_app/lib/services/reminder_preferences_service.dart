import 'package:shared_preferences/shared_preferences.dart';

/// Local, on-device storage for the two notification preferences the
/// user can customize on the Budget tab — a repeating savings milestone
/// alert, and a scheduled daily/weekly/monthly reminder. No backend
/// involvement; these are personal device settings, not synced data.
class ReminderPreferencesService {
  static const _kMilestoneEnabled = 'reminder_milestone_enabled';
  static const _kMilestoneAmount = 'reminder_milestone_amount';
  static const _kLastMilestoneNotified = 'reminder_last_milestone_notified';

  static const _kReminderEnabled = 'reminder_schedule_enabled';
  static const _kReminderFrequency = 'reminder_schedule_frequency';
  static const _kReminderHour = 'reminder_schedule_hour';
  static const _kReminderMinute = 'reminder_schedule_minute';
  static const _kReminderWeekday = 'reminder_schedule_weekday';
  static const _kReminderDayOfMonth = 'reminder_schedule_day_of_month';

  // ---- Milestone ----

  static Future<bool> getMilestoneEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kMilestoneEnabled) ?? false;

  static Future<void> setMilestoneEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_kMilestoneEnabled, value);

  static Future<double> getMilestoneAmount() async =>
      (await SharedPreferences.getInstance()).getDouble(_kMilestoneAmount) ?? 500;

  static Future<void> setMilestoneAmount(double value) async =>
      (await SharedPreferences.getInstance()).setDouble(_kMilestoneAmount, value);

  static Future<double> getLastMilestoneNotified() async =>
      (await SharedPreferences.getInstance()).getDouble(_kLastMilestoneNotified) ?? 0;

  static Future<void> setLastMilestoneNotified(double value) async =>
      (await SharedPreferences.getInstance()).setDouble(_kLastMilestoneNotified, value);

  // ---- Recurring reminder ----

  static Future<bool> getReminderEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kReminderEnabled) ?? false;

  static Future<void> setReminderEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_kReminderEnabled, value);

  /// 'daily' | 'weekly' | 'monthly'
  static Future<String> getReminderFrequency() async =>
      (await SharedPreferences.getInstance()).getString(_kReminderFrequency) ?? 'daily';

  static Future<void> setReminderFrequency(String value) async =>
      (await SharedPreferences.getInstance()).setString(_kReminderFrequency, value);

  static Future<int> getReminderHour() async =>
      (await SharedPreferences.getInstance()).getInt(_kReminderHour) ?? 20;

  static Future<int> getReminderMinute() async =>
      (await SharedPreferences.getInstance()).getInt(_kReminderMinute) ?? 0;

  static Future<void> setReminderTime(int hour, int minute) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kReminderHour, hour);
    await prefs.setInt(_kReminderMinute, minute);
  }

  /// 1 (Monday) .. 7 (Sunday) — matches DateTime.weekday.
  static Future<int> getReminderWeekday() async =>
      (await SharedPreferences.getInstance()).getInt(_kReminderWeekday) ?? DateTime.monday;

  static Future<void> setReminderWeekday(int value) async =>
      (await SharedPreferences.getInstance()).setInt(_kReminderWeekday, value);

  /// 1..28 — capped at 28 so every month can actually reach the chosen day.
  static Future<int> getReminderDayOfMonth() async =>
      (await SharedPreferences.getInstance()).getInt(_kReminderDayOfMonth) ?? 1;

  static Future<void> setReminderDayOfMonth(int value) async =>
      (await SharedPreferences.getInstance()).setInt(_kReminderDayOfMonth, value);
}
