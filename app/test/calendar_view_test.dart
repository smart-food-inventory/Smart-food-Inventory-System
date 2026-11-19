import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/calendar_screen.dart';
import 'package:smart_fridge/utils/inventory.dart';

final today = DateTime(2026, 9, 10);

const yogurt = InventoryItem(
  key: 'y',
  name: 'Yogurt',
  expiration: '2026-09-10',
);
const cheese = InventoryItem(
  key: 'c',
  name: 'Cheese',
  expiration: '2026-10-01',
);
const old = InventoryItem(key: 'o', name: 'Old ham', expiration: '2026-09-01');
const soup = InventoryItem(key: 's', name: 'Soup', expiration: '');

Future<void> pump(WidgetTester tester, List<InventoryItem> items) async {
  tester.view.physicalSize = const Size(430, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CalendarView(items: items, now: today),
      ),
    ),
  );
}

void main() {
  test('date text', () {
    expect(longDate(DateTime(2026, 11, 12)), 'Thursday, November 12');
    expect(shortDate(DateTime(2026, 11, 12)), 'Nov 12');
  });

  testWidgets('today shows what expires today', (tester) async {
    await pump(tester, const [yogurt, cheese, old, soup]);
    expect(find.text('Today, Sep 10'), findsOneWidget);
    expect(find.byKey(const ValueKey('day_y')), findsOneWidget);
    expect(find.text('Next expiry: today'), findsOneWidget);
  });

  testWidgets('coming up lists dated items soonest first, not expired ones', (
    tester,
  ) async {
    await pump(tester, const [cheese, yogurt, old, soup]);
    expect(find.byKey(const ValueKey('upcoming_y')), findsOneWidget);
    expect(find.byKey(const ValueKey('upcoming_c')), findsOneWidget);
    expect(find.byKey(const ValueKey('upcoming_o')), findsNothing);
    expect(find.byKey(const ValueKey('upcoming_s')), findsNothing);
    expect(find.text('1 without a date'), findsOneWidget);
    final y = tester.getTopLeft(find.byKey(const ValueKey('upcoming_y'))).dy;
    final c = tester.getTopLeft(find.byKey(const ValueKey('upcoming_c'))).dy;
    expect(y, lessThan(c));
  });

  testWidgets('empty fridge', (tester) async {
    await pump(tester, const []);
    expect(find.text('Nothing in your fridge yet'), findsOneWidget);
    expect(find.text('Nothing coming up'), findsOneWidget);
    expect(find.text('Nothing expires on this day.'), findsOneWidget);
  });

  testWidgets('year view opens a month', (tester) async {
    await pump(tester, const [yogurt, cheese]);
    await tester.tap(find.byKey(const Key('calendar_toggle')));
    await tester.pump();
    expect(find.text('2026'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('month_10')));
    await tester.pumpAndSettle();
    expect(find.text('October 2026'), findsOneWidget);
  });
}
