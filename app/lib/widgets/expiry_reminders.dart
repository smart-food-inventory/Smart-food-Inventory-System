import 'dart:async';

import 'package:flutter/material.dart';

import '../services/reminder_service.dart';
import '../services/user_db.dart';
import '../utils/expiry.dart';
import '../utils/inventory.dart';
import '../utils/reminders.dart';

/// Keeps the daily expiry reminders (#19) in step with the fridge.
///
/// Whenever the inventory or the "remind me N days before" setting changes,
/// every reminder is planned again and replaces the old ones, so eaten
/// items stop reminding and nothing is sent twice. Where the phone can't
/// schedule notifications (the web build), it shows the same message inside
/// the app once per day instead.
class ExpiryReminders extends StatefulWidget {
  const ExpiryReminders({
    super.key,
    required this.child,
    this.items,
    this.reminderDays,
    this.sink,
    this.clock,
  });

  final Widget child;

  /// For tests; default to the household's `fridge_items` and
  /// `settings/reminderDays`.
  final Stream<List<InventoryItem>>? items;
  final Stream<int>? reminderDays;
  final ReminderSink? sink;
  final DateTime Function()? clock;

  @override
  State<ExpiryReminders> createState() => _ExpiryRemindersState();
}

class _ExpiryRemindersState extends State<ExpiryReminders> {
  final _subs = <StreamSubscription<Object?>>[];
  List<InventoryItem>? _items;
  int _days = kExpiringSoonDays;
  Timer? _debounce;
  DateTime? _nudgedOn;

  ReminderSink get _sink => widget.sink ?? LocalNotificationSink.instance;
  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    Stream<List<InventoryItem>>? items = widget.items;
    Stream<int>? days = widget.reminderDays;
    try {
      items ??= userRef('fridge_items').onValue
          .map((e) => itemsFromSnapshot(e.snapshot.value));
      days ??= userRef('settings/reminderDays').onValue
          .map((e) => readReminderDays(e.snapshot.value));
    } catch (_) {
      // No Firebase (widget tests of other screens): nothing to remind.
    }
    if (items != null) {
      _subs.add(
        items.listen((list) {
          _items = list;
          _changed();
        }, onError: (_) {}),
      );
    }
    if (days != null) {
      _subs.add(
        days.listen((d) {
          _days = d;
          _changed();
        }, onError: (_) {}),
      );
    }
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), _apply);
  }

  Future<void> _apply() async {
    final items = _items;
    if (items == null || !mounted) return;
    final now = _now();
    if (_sink.supported) {
      try {
        await _sink.replaceAll(
          planReminders(items, now: now, windowDays: _days),
        );
      } catch (e) {
        debugPrint('Could not schedule reminders: $e');
      }
      return;
    }
    _nudge(items, now);
  }

  /// In-app version for the web: once a day, a note at the bottom.
  void _nudge(List<InventoryItem> items, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    if (_nudgedOn == today || _days <= 0) return;
    final soon = expiringSoon(items, now: now, windowDays: _days);
    if (soon.isEmpty) return;
    _nudgedOn = today;
    final msg = reminderMessage([
      for (final i in soon) (name: i.name, days: i.daysLeft(now: now)!),
    ]);
    final text = soon.length == 1
        ? msg.body
        : '${msg.title}: '
              '${msg.body.replaceAll('\n', ', ')}';
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        key: const Key('expiry_nudge'),
        content: Text(text),
        duration: const Duration(seconds: 8),
        showCloseIcon: true,
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The stored setting, falling back to [kExpiringSoonDays].
int readReminderDays(Object? value) {
  if (value is num && kReminderDayChoices.contains(value.toInt())) {
    return value.toInt();
  }
  return kExpiringSoonDays;
}

/// "3 days before", "Off".
String reminderChoiceLabel(int days) => switch (days) {
  0 => 'Off',
  1 => '1 day before',
  _ => '$days days before',
};
