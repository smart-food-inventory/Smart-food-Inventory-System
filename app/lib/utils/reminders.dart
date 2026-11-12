import 'expiry.dart';
import 'inventory.dart';

/// Hour of the day (local time) the daily expiry check goes off.
const kReminderHour = 9;

/// iOS keeps at most 64 pending notifications; stay well under it.
const kMaxScheduledReminders = 60;

/// Choices for "remind me N days before". 0 turns reminders off.
const kReminderDayChoices = [0, 1, 2, 3, 5, 7];

/// One notification: everything expiring soon, as of 9 am on one day.
class PlannedReminder {
  const PlannedReminder({
    required this.id,
    required this.at,
    required this.title,
    required this.body,
  });

  /// Stable per day, so rescheduling replaces a day's notification instead
  /// of adding a second one (#19: no duplicates).
  final int id;
  final DateTime at;
  final String title;
  final String body;

  @override
  String toString() => 'PlannedReminder($id, $at, $body)';
}

/// "Yogurt expires in 2 days", "Milk expires today".
String reminderLine(String name, int days) {
  if (days <= 0) return '$name expires today';
  if (days == 1) return '$name expires tomorrow';
  return '$name expires in $days days';
}

/// The day's message: the item itself when there's one, a count and a list
/// when there are more.
({String title, String body}) reminderMessage(
  List<({String name, int days})> due,
) {
  final sorted = [...due]..sort((a, b) => a.days.compareTo(b.days));
  if (sorted.length == 1) {
    return (
      title: 'Use it soon',
      body: reminderLine(sorted.first.name, sorted.first.days),
    );
  }
  final lines = sorted.map((d) => reminderLine(d.name, d.days)).toList();
  final shown = lines.take(4).join('\n');
  final more = lines.length > 4 ? '\n+${lines.length - 4} more' : '';
  return (title: '${sorted.length} items expire soon', body: '$shown$more');
}

/// Plans the daily expiry check (#19): for each coming day at
/// [kReminderHour], which items expire within [windowDays]. Items with no
/// date, and days that have already passed 9 am, are skipped.
List<PlannedReminder> planReminders(
  Iterable<InventoryItem> items, {
  required DateTime now,
  int windowDays = kExpiringSoonDays,
}) {
  if (windowDays <= 0) return const [];
  final today = DateTime(now.year, now.month, now.day);

  // day offset from today -> items due that day
  final byDay = <int, List<({String name, int days})>>{};
  for (final item in items) {
    final left = item.daysLeft(now: now);
    if (left == null || left < 0) continue;
    for (var k = 0; k <= windowDays && k <= left; k++) {
      final day = left - k; // when the item has k days left
      byDay.putIfAbsent(day, () => []).add((name: item.name, days: k));
    }
  }

  final plans = <PlannedReminder>[];
  final days = byDay.keys.toList()..sort();
  for (final offset in days) {
    final date = DateTime(today.year, today.month, today.day + offset);
    final at = DateTime(date.year, date.month, date.day, kReminderHour);
    if (!at.isAfter(now)) continue;
    final msg = reminderMessage(byDay[offset]!);
    plans.add(
      PlannedReminder(
        id: _dayId(date),
        at: at,
        title: msg.title,
        body: msg.body,
      ),
    );
    if (plans.length >= kMaxScheduledReminders) break;
  }
  return plans;
}

/// Items expiring from today through [windowDays], for the in-app nudge.
List<InventoryItem> expiringSoon(
  Iterable<InventoryItem> items, {
  required DateTime now,
  int windowDays = kExpiringSoonDays,
}) {
  return items.where((i) {
    final d = i.daysLeft(now: now);
    return d != null && d >= 0 && d <= windowDays;
  }).toList();
}

int _dayId(DateTime date) => DateTime.utc(
  date.year,
  date.month,
  date.day,
).difference(DateTime.utc(2020)).inDays;
