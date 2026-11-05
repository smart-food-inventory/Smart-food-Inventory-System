import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../utils/reminders.dart';

/// Where planned reminders go. Swapped out in tests.
abstract class ReminderSink {
  /// True where the phone can show scheduled notifications.
  bool get supported;

  /// Replaces every scheduled reminder with [plans].
  Future<void> replaceAll(List<PlannedReminder> plans);
}

/// Phone notifications, scheduled on the device itself (#19). They fire
/// even when the app is closed and the phone is offline. Not available on
/// the web build, which gets an in-app reminder instead.
class LocalNotificationSink implements ReminderSink {
  LocalNotificationSink._();
  static final instance = LocalNotificationSink._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'expiry_reminders',
      'Expiry reminders',
      channelDescription: 'A daily note about food that expires soon',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ),
    iOS: DarwinNotificationDetails(),
  );

  @override
  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _init() async {
    if (_ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
    _ready = true;
  }

  @override
  Future<void> replaceAll(List<PlannedReminder> plans) async {
    if (!supported) return;
    await _init();
    await _plugin.cancelAll();
    for (final p in plans) {
      await _plugin.zonedSchedule(
        id: p.id,
        title: p.title,
        body: p.body,
        // The plan is in local time; UTC names the same instant without
        // needing the time-zone database.
        scheduledDate: tz.TZDateTime.from(p.at, tz.UTC),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }
}
