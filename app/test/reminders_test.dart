import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/services/reminder_service.dart';
import 'package:smart_fridge/utils/inventory.dart';
import 'package:smart_fridge/utils/reminders.dart';
import 'package:smart_fridge/widgets/expiry_reminders.dart';

InventoryItem item(String name, String exp) =>
    InventoryItem(key: name, name: name, expiration: exp);

void main() {
  // 09/10/2026, 8 am: before the daily check.
  final morning = DateTime(2026, 9, 10, 8);

  group('planReminders', () {
    test(
      'acceptance: Yogurt expiring 09/12 says "expires in 2 days" today',
      () {
        final plans = planReminders(
          [item('Yogurt', '2026-09-12')],
          now: morning,
          windowDays: 3,
        );
        expect(plans.first.at, DateTime(2026, 9, 10, kReminderHour));
        expect(plans.first.body, 'Yogurt expires in 2 days');
        expect(plans.map((p) => p.body), [
          'Yogurt expires in 2 days',
          'Yogurt expires tomorrow',
          'Yogurt expires today',
        ]);
      },
    );

    test('starts the window days before, not earlier', () {
      final plans = planReminders(
        [item('Cheese', '2026-10-01')],
        now: morning,
        windowDays: 3,
      );
      expect(plans.first.at, DateTime(2026, 9, 28, kReminderHour));
      expect(plans.first.body, 'Cheese expires in 3 days');
      expect(plans, hasLength(4));
    });

    test('skips a time that has already passed today', () {
      final afternoon = DateTime(2026, 9, 10, 15);
      final plans = planReminders([
        item('Yogurt', '2026-09-12'),
      ], now: afternoon);
      expect(plans.first.at, DateTime(2026, 9, 11, kReminderHour));
      expect(plans.first.body, 'Yogurt expires tomorrow');
    });

    test('one notification per day, listing every item', () {
      final plans = planReminders(
        [item('Milk', '2026-09-11'), item('Eggs', '2026-09-11')],
        now: morning,
        windowDays: 1,
      );
      expect(plans, hasLength(2));
      expect(plans.first.title, '2 items expire soon');
      expect(plans.first.body, contains('Milk expires tomorrow'));
      expect(plans.first.body, contains('Eggs expires tomorrow'));
      expect(plans.map((p) => p.id).toSet(), hasLength(2));
    });

    test('ids are the same each time, so a reschedule replaces, not adds', () {
      final a = planReminders([item('Milk', '2026-09-12')], now: morning);
      final b = planReminders([
        item('Milk', '2026-09-12'),
        item('Jam', '2026-09-12'),
      ], now: morning);
      expect(a.map((p) => p.id), b.map((p) => p.id));
    });

    test('no reminders for undated, expired items, or when off', () {
      expect(planReminders([item('Bread', '')], now: morning), isEmpty);
      expect(planReminders([item('Old', '2026-09-01')], now: morning), isEmpty);
      expect(
        planReminders(
          [item('Milk', '2026-09-11')],
          now: morning,
          windowDays: 0,
        ),
        isEmpty,
      );
    });

    test('caps how many are scheduled', () {
      final many = [
        for (var i = 0; i < 100; i++)
          item(
            'Item $i',
            DateTime(
              2026,
              9,
              11,
            ).add(Duration(days: i)).toIso8601String().substring(0, 10),
          ),
      ];
      final plans = planReminders(many, now: morning);
      expect(plans.length, kMaxScheduledReminders);
    });
  });

  group('reminder settings', () {
    test('reads the stored number of days, else the default', () {
      expect(readReminderDays(5), 5);
      expect(readReminderDays(0), 0);
      expect(readReminderDays(null), 3);
      expect(readReminderDays(42), 3);
    });

    test('labels', () {
      expect(reminderChoiceLabel(0), 'Off');
      expect(reminderChoiceLabel(1), '1 day before');
      expect(reminderChoiceLabel(3), '3 days before');
    });
  });

  group('ExpiryReminders', () {
    testWidgets('reschedules when an item is eaten', (tester) async {
      final items = StreamController<List<InventoryItem>>();
      addTearDown(items.close);
      final sink = _FakeSink(supported: true);
      await tester.pumpWidget(
        MaterialApp(
          home: ExpiryReminders(
            items: items.stream,
            reminderDays: Stream.value(3),
            sink: sink,
            clock: () => morning,
            child: const SizedBox(),
          ),
        ),
      );
      items.add([item('Yogurt', '2026-09-12')]);
      await tester.pump(const Duration(seconds: 1));
      expect(sink.last.first.body, 'Yogurt expires in 2 days');

      items.add([]); // Eaten
      await tester.pump(const Duration(seconds: 1));
      expect(sink.last, isEmpty);
    });

    testWidgets('signing out clears the phone\'s reminders', (tester) async {
      final items = StreamController<List<InventoryItem>>();
      addTearDown(items.close);
      final sink = _FakeSink(supported: true);
      await tester.pumpWidget(
        MaterialApp(
          home: ExpiryReminders(
            items: items.stream,
            reminderDays: Stream.value(3),
            sink: sink,
            clock: () => morning,
            child: const SizedBox(),
          ),
        ),
      );
      items.add([item('Yogurt', '2026-09-12')]);
      await tester.pump(const Duration(seconds: 1));
      expect(sink.last, isNotEmpty);

      // Signed out: the signed-in part of the app goes away.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
      expect(sink.last, isEmpty);
      expect(sink.calls, 2);
    });

    testWidgets('nothing is cleared if nothing was scheduled', (tester) async {
      final sink = _FakeSink(supported: true);
      await tester.pumpWidget(
        MaterialApp(
          home: ExpiryReminders(
            items: const Stream.empty(),
            reminderDays: Stream.value(3),
            sink: sink,
            child: const SizedBox(),
          ),
        ),
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
      expect(sink.calls, 0);
    });

    testWidgets('on the web, shows the reminder in the app once a day', (
      tester,
    ) async {
      final items = StreamController<List<InventoryItem>>();
      addTearDown(items.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpiryReminders(
              items: items.stream,
              reminderDays: Stream.value(3),
              sink: _FakeSink(supported: false),
              clock: () => morning,
              child: const SizedBox(),
            ),
          ),
        ),
      );
      items.add([item('Yogurt', '2026-09-12')]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Yogurt expires in 2 days'), findsOneWidget);

      ScaffoldMessenger.of(tester.element(find.byType(SizedBox).first))
          .removeCurrentSnackBar();
      items.add([item('Yogurt', '2026-09-12')]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('expiry_nudge')), findsNothing);
    });
  });
}

class _FakeSink implements ReminderSink {
  _FakeSink({required this.supported});

  @override
  final bool supported;
  List<PlannedReminder> last = const [];
  int calls = 0;

  @override
  Future<void> replaceAll(List<PlannedReminder> plans) async {
    calls++;
    last = plans;
  }
}
