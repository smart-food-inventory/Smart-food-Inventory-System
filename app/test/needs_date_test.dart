import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/fridge_screen.dart';
import 'package:smart_fridge/utils/inventory.dart';

final today = DateTime(2026, 9, 10);

const soup = InventoryItem(key: 's', name: 'Soup', expiration: '');
const milk = InventoryItem(key: 'm', name: 'Milk', expiration: '2026-09-20');

void main() {
  final updates = <Map<String, Object?>>[];

  setUp(updates.clear);

  Future<void> pump(WidgetTester tester, List<InventoryItem> items) async {
    tester.view.physicalSize = const Size(430, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FridgeView(
            items: items,
            now: today,
            showSignOut: false,
            onEaten: (_) {},
            onDelete: (_) {},
            onUpdate: (_, changes) => updates.add(changes),
            onAddItem: () {},
          ),
        ),
      ),
    );
  }

  testWidgets('a dateless item shows a tappable "Add date" badge', (
    tester,
  ) async {
    await pump(tester, [soup]);
    expect(find.byKey(const Key('needs_date_s')), findsOneWidget);
    expect(find.text('Add date'), findsOneWidget);
  });

  testWidgets('dated items have no badge', (tester) async {
    await pump(tester, [milk]);
    expect(find.byKey(const Key('needs_date_m')), findsNothing);
  });

  testWidgets('tapping the badge and picking a date saves that date', (
    tester,
  ) async {
    await pump(tester, [soup]);
    await tester.tap(find.byKey(const Key('needs_date_s')));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(updates, [
      {'expiration': '2026-09-10'},
    ]);
  });

  testWidgets('cancelling the picker changes nothing', (tester) async {
    await pump(tester, [soup]);
    await tester.tap(find.byKey(const Key('needs_date_s')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(updates, isEmpty);
  });

  test('dateless items sort after dated ones', () {
    final sorted = sortBySoonest([soup, milk], now: today);
    expect(sorted.map((i) => i.name), ['Milk', 'Soup']);
  });

  testWidgets('a dateless item counts toward "needs attention"', (
    tester,
  ) async {
    await pump(tester, [soup, milk]);
    expect(
      find.descendant(
        of: find.byKey(const Key('stat_expiring')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
  });
}
