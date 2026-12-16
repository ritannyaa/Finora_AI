import 'dart:io';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz;

import 'api_service.dart';
import 'subscription_service.dart';
import 'reminder_preferences_service.dart';

class NotificationService {
  static final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static bool _initialized = false;

  /// Bumped every time a demo "sms_import" push completes — screens that
  /// care (e.g. HomeScreen) listen to this to refresh transaction data
  /// live, without any tighter coupling to the notification pipeline.
  static final ValueNotifier<int> importEvents = ValueNotifier(0);

  static Future<void> initialize() async {
    if (_initialized) return;
    try {
      await _requestPermission();
      await _setupLocalNotifications();
      await _initializeTimeZone();

      try {
        if (Platform.isIOS) {
          final apnsToken = await _messaging.getAPNSToken();
          if (apnsToken == null) {
            debugPrint('⚠️ APNs unavailable (Simulator) — Local notifs still work');
          }
        }
        final token = await _messaging.getToken();
        if (token != null) {
          debugPrint('✅ FCM Token: ${token.substring(0, 30)}...');
          await _registerTokenWithBackend(token);
        }
      } catch (e) {
        debugPrint('⚠️ FCM unavailable (probably Simulator)');
      }

      _messaging.onTokenRefresh.listen(_registerTokenWithBackend);
      FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
      FirebaseMessaging.onMessageOpenedApp.listen(_handleMessageTap);

      _initialized = true;
      debugPrint('✅ NotificationService ready');
    } catch (e) {
      debugPrint('❌ Notification init failed: $e');
    }
  }

  static Future<void> _requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true, badge: true, sound: true,
    );
    debugPrint(settings.authorizationStatus == AuthorizationStatus.authorized
        ? '✅ Notification permission granted'
        : '⚠️ Notification permission: ${settings.authorizationStatus}');
  }

  static Future<void> _setupLocalNotifications() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    await _localNotifications.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
    );

    const channel = AndroidNotificationChannel(
      'ai_finance_channel',
      'Finora Notifications',
      description: 'Subscription reminders',
      importance: Importance.high,
    );

    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }

  /// Scheduled reminders (zonedSchedule) need to know the device's real
  /// timezone, not just UTC, or a "remind me at 8pm" would fire at 8pm
  /// UTC instead of the user's actual local evening.
  static Future<void> _initializeTimeZone() async {
    try {
      tz.initializeTimeZones();
      final name = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(name));
    } catch (e) {
      debugPrint('⚠️ Timezone init failed, scheduled reminders may use UTC: $e');
    }
  }

  static Future<void> _registerTokenWithBackend(String token) async {
    try {
      final deviceType = Platform.isIOS ? 'ios' : 'android';
      await SubscriptionService.registerFCMToken(
        fcmToken: token, deviceType: deviceType,
      );
    } catch (e) {
      debugPrint('❌ Token registration failed: $e');
    }
  }

  static void _handleForegroundMessage(RemoteMessage message) {
    _localNotifications.show(
      message.hashCode,
      message.notification?.title ?? 'Finora',
      message.notification?.body ?? '',
      _defaultDetails,
    );

    if (message.data['type'] == 'sms_import') {
      _processSmsImport(message);
    }
  }

  static void _handleMessageTap(RemoteMessage message) {
    debugPrint('👆 Notification tapped: ${message.data}');
    if (message.data['type'] == 'sms_import') {
      _processSmsImport(message);
    }
  }

  /// Demo pipeline: a push notification tagged `type: sms_import` is
  /// treated like an incoming bank SMS — its body text is sent through
  /// the same AI-parsing pipeline used for CSV/PDF import, saved as a
  /// transaction with source 'sms', then confirmed with a follow-up
  /// notification. See notes on [importEvents] for how the UI picks it up.
  static Future<void> _processSmsImport(RemoteMessage message) async {
    final bodyFromData = message.data['sms_body']?.toString().trim() ?? '';
    final text =
        bodyFromData.isNotEmpty ? bodyFromData : (message.notification?.body ?? '');
    await _importSmsText(text);
  }

  /// Simulates an incoming bank/UPI SMS entirely in-app — no push
  /// notification involved. `xcrun simctl push` doesn't reliably reach
  /// Firebase's onMessage stream on iOS Simulator (confirmed: no OS-level
  /// banner and no Dart-side callback fire at all), so this is the
  /// dependable way to demo the "SMS arrives -> gets imported" flow.
  static Future<void> simulateSmsImport({String? text, String sender = 'SBI Bank'}) async {
    final body = text ??
        'Rs.499.00 debited from A/c XX1234 on ${_todayForSms()} to NETFLIX. '
            'Avl Bal Rs.42,501.00 -SBI';

    await _localNotifications.show(
      DateTime.now().millisecondsSinceEpoch % 100000,
      sender,
      body,
      _defaultDetails,
    );

    await _importSmsText(body);
  }

  /// A handful of realistic bank/UPI alerts, one per merchant, so a demo
  /// shows a variety of categories instead of the same Netflix message
  /// repeated. Delivered one at a time via [simulateSmsBatch].
  static List<({String sender, String body})> _demoMessages() {
    final date = _todayForSms();
    return [
      (
        sender: 'SBI Bank',
        body: 'Rs.499.00 debited from A/c XX1234 on $date to NETFLIX. '
            'Avl Bal Rs.42,501.00 -SBI',
      ),
      (
        sender: 'SBI Bank',
        body: 'Rs.250.00 debited from A/c XX1234 on $date to SWIGGY. '
            'Avl Bal Rs.42,251.00 -SBI',
      ),
      (
        sender: 'HDFC Bank',
        body: 'Rs.1,299.00 spent on HDFC Bank Card XX5678 at AMAZON on $date. '
            'Avl Limit Rs.48,701.00',
      ),
      (
        sender: 'ICICI Bank',
        body: 'Rs.899.00 debited via UPI to BIGBASKET on $date. '
            'UPI Ref No 123456789012 -ICICI Bank',
      ),
      (
        sender: 'Paytm',
        body: 'Rs.180.00 paid to OLA via Paytm UPI on $date. Ref No 987654321',
      ),
      (
        sender: 'SBI Bank',
        body: 'Rs.650.00 debited from A/c XX1234 on $date towards ELECTRICITY BILL '
            'payment. Avl Bal Rs.41,601.00 -SBI',
      ),
    ];
  }

  /// Delivers several demo SMS alerts one after another, each fully
  /// processed (notification shown, AI-parsed, saved, confirmed) before
  /// the next one is sent — so the screen shows a steady stream instead
  /// of a stack of notifications appearing all at once.
  static Future<void> simulateSmsBatch({
    Duration gap = const Duration(seconds: 3),
  }) async {
    for (final message in _demoMessages()) {
      await simulateSmsImport(text: message.body, sender: message.sender);
      await Future.delayed(gap);
    }
  }

  static String _todayForSms() {
    final now = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final yy = (now.year % 100).toString().padLeft(2, '0');
    return '${now.day.toString().padLeft(2, '0')}-${months[now.month - 1]}-$yy';
  }

  static Future<void> _importSmsText(String text) async {
    if (text.trim().isEmpty) return;

    try {
      final result =
          await ApiService.importSms(text, receivedAt: DateTime.now());
      final txn = result['transaction'] as Map<String, dynamic>?;
      final merchant = _capitalize((txn?['description'] ?? 'transaction').toString());
      final amount = txn?['amount'];
      final sign = txn?['direction'] == 'credit' ? '+' : '';
      final label = amount is num
          ? '$merchant · $sign₹${amount.toStringAsFixed(0)}'
          : merchant;

      final isDuplicate = result['duplicate'] == true;
      await _localNotifications.show(
        DateTime.now().millisecondsSinceEpoch % 100000,
        isDuplicate ? 'Already imported' : 'Transaction imported',
        isDuplicate ? '$label was imported earlier — skipped' : label,
        _defaultDetails,
      );
      if (!isDuplicate) importEvents.value++;
    } catch (e) {
      debugPrint('SMS import failed: $e');
      await _localNotifications.show(
        DateTime.now().millisecondsSinceEpoch % 100000,
        'Import failed',
        'Could not read that message as a transaction',
        _defaultDetails,
      );
    }
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  static NotificationDetails get _defaultDetails => const NotificationDetails(
        android: AndroidNotificationDetails(
          'ai_finance_channel',
          'Finora Notifications',
          channelDescription: 'Subscription reminders',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

  /// Checks the user's live savings total against their configured
  /// milestone amount (Budget tab > Notification Preferences) and fires
  /// a celebratory notification for every new multiple crossed since
  /// last time — e.g. going from ₹300 to ₹1,200 with a ₹500 milestone
  /// notifies once for ₹500 and once for ₹1,000, not just the latest.
  static Future<void> checkSavingsMilestone(double currentTotal) async {
    final enabled = await ReminderPreferencesService.getMilestoneEnabled();
    if (!enabled) return;

    final amount = await ReminderPreferencesService.getMilestoneAmount();
    if (amount <= 0) return;

    var lastNotified = await ReminderPreferencesService.getLastMilestoneNotified();

    while (currentTotal >= lastNotified + amount) {
      lastNotified += amount;
      await _localNotifications.show(
        DateTime.now().millisecondsSinceEpoch % 100000,
        'Savings milestone reached',
        "You've saved ₹${lastNotified.toStringAsFixed(0)} — keep it up!",
        _defaultDetails,
      );
    }

    if (lastNotified > await ReminderPreferencesService.getLastMilestoneNotified()) {
      await ReminderPreferencesService.setLastMilestoneNotified(lastNotified);
    }
  }

  static const int _recurringReminderId = 987654;

  /// Schedules a real OS-level recurring notification (fires even if the
  /// app isn't open) for the frequency/time the user picked in Budget >
  /// Notification Preferences. Content is static — there's no way to run
  /// app logic at native-scheduled fire time, so this is a plain nudge.
  static Future<void> scheduleRecurringReminder({
    required String frequency, // 'daily' | 'weekly' | 'monthly'
    required int hour,
    required int minute,
    int? weekday,
    int? dayOfMonth,
  }) async {
    await cancelRecurringReminder();

    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);

    DateTimeComponents matchComponents;
    switch (frequency) {
      case 'weekly':
        final targetWeekday = weekday ?? DateTime.monday;
        while (scheduled.weekday != targetWeekday || !scheduled.isAfter(now)) {
          scheduled = scheduled.add(const Duration(days: 1));
        }
        matchComponents = DateTimeComponents.dayOfWeekAndTime;
        break;
      case 'monthly':
        final targetDay = dayOfMonth ?? 1;
        scheduled = tz.TZDateTime(tz.local, now.year, now.month, targetDay, hour, minute);
        if (!scheduled.isAfter(now)) {
          scheduled = tz.TZDateTime(tz.local, now.year, now.month + 1, targetDay, hour, minute);
        }
        matchComponents = DateTimeComponents.dayOfMonthAndTime;
        break;
      default: // daily
        if (!scheduled.isAfter(now)) {
          scheduled = scheduled.add(const Duration(days: 1));
        }
        matchComponents = DateTimeComponents.time;
    }

    await _localNotifications.zonedSchedule(
      _recurringReminderId,
      'Money check-in',
      "It's time for your $frequency budget check-in",
      scheduled,
      _defaultDetails,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: matchComponents,
    );
    debugPrint('✅ Recurring reminder scheduled: $frequency at $hour:$minute (next: $scheduled)');
  }

  static Future<void> cancelRecurringReminder() async {
    await _localNotifications.cancel(_recurringReminderId);
  }

  static const int _savingsReminderId = 987655;

  /// Weekly "move your round-ups" reminder. Re-scheduled after every
  /// savings refresh, so the amount in the text stays current. Pass
  /// `weekday` as 0 = Monday … 6 = Sunday (the backend's convention).
  static Future<void> scheduleSavingsTransferReminder({
    required int weekday,
    required double amount,
    required String goalName,
    int hour = 10,
  }) async {
    await cancelSavingsTransferReminder();
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour);
    while (scheduled.weekday != weekday + 1 || !scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    await _localNotifications.zonedSchedule(
      _savingsReminderId,
      'Round-ups ready to save',
      'Move ₹${amount.toStringAsFixed(0)} to your $goalName savings — open Finora to transfer.',
      scheduled,
      _defaultDetails,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }

  static Future<void> cancelSavingsTransferReminder() async {
    await _localNotifications.cancel(_savingsReminderId);
  }

  static Future<void> showSubscriptionReminder({
    required String merchant,
    required double amount,
    required int daysAway,
  }) async {
    final displayName = merchant[0].toUpperCase() + merchant.substring(1);
    debugPrint('🔔 Sending reminder: $displayName in $daysAway days');
    await _localNotifications.show(
      merchant.hashCode,
      '$displayName renews soon',
      'You\'ll be charged ₹${amount.toStringAsFixed(0)} in $daysAway ${daysAway == 1 ? 'day' : 'days'}',
      _defaultDetails,
    );
    debugPrint('✅ Reminder shown: $displayName');
  }

  static const String _shownAlertsKey = 'financial_alerts_notified';

  /// Local notification for a new high-severity financial alert. Each alert
  /// id is notified at most once on this device (ids kept in preferences),
  /// so refreshing the Intelligence hub never repeats a notification.
  static Future<void> showFinancialAlert({
    required String id,
    required String title,
    required String body,
  }) async {
    if (!_initialized || id.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final shown = prefs.getStringList(_shownAlertsKey) ?? <String>[];
      if (shown.contains(id)) return;
      await _localNotifications.show(id.hashCode & 0x7fffffff, title, body, _defaultDetails);
      shown.add(id);
      // keep the list bounded
      await prefs.setStringList(
          _shownAlertsKey, shown.length > 200 ? shown.sublist(shown.length - 200) : shown);
    } catch (e) {
      debugPrint('Financial alert notification skipped: $e');
    }
  }

  /// Enhanced with debug logs to diagnose issues
  static Future<int> sendAllPendingReminders(List<dynamic> subscriptions) async {
    int sent = 0;
    final now = DateTime.now();
    
    debugPrint('🔍 Checking ${subscriptions.length} subscriptions for reminders...');
    debugPrint('🔍 Today is: ${now.toIso8601String().substring(0, 10)}');

    for (var sub in subscriptions) {
      final merchant = sub.merchant;
      final nextDateStr = sub.nextExpectedDate;
      final isCancelled = sub.isCancelled;
      
      debugPrint('---');
      debugPrint('  Merchant: $merchant');
      debugPrint('  Cancelled: $isCancelled');
      debugPrint('  Next expected date: $nextDateStr');
      
      if (isCancelled) {
        debugPrint('  → SKIP (cancelled)');
        continue;
      }
      
      if (nextDateStr == null || nextDateStr.isEmpty) {
        debugPrint('  → SKIP (no date)');
        continue;
      }

      try {
        final nextDate = DateTime.parse(nextDateStr);
        final today = DateTime(now.year, now.month, now.day);
        final targetDay = DateTime(nextDate.year, nextDate.month, nextDate.day);
        final daysAway = targetDay.difference(today).inDays;

        debugPrint('  Days away: $daysAway');

        // Send reminder if payment is 0-7 days away (widened window)
        if (daysAway >= 0 && daysAway <= 7) {
          await showSubscriptionReminder(
            merchant: merchant,
            amount: sub.estimatedAmount,
            daysAway: daysAway,
          );
          sent++;
          debugPrint('  ✅ Reminder sent!');
        } else {
          debugPrint('  → SKIP (not in 0-7 day window)');
        }
      } catch (e) {
        debugPrint('  ❌ Error: $e');
      }
    }

    debugPrint('---');
    debugPrint('📊 TOTAL SENT: $sent notifications');
    return sent;
  }

  static Future<void> cancelAll() async {
    await _localNotifications.cancelAll();
  }
}

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  debugPrint('📩 Background message: ${message.notification?.title}');
}
