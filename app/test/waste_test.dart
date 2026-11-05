import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/fridge_screen.dart';
import 'package:smart_fridge/utils/inventory.dart';
import 'package:smart_fridge/utils/waste.dart';

void main() {
  final now = DateTime(2026, 9, 30, 12);
  int ms(DateTime d) => d.millisecondsSinceEpoch;

  group('WasteSummary', () {
    test('counts eaten and thrown out in the last 30 days', () {
      final s = WasteSummary.fromHistory({
        'a': {'outcome': 'eaten', 'at': ms(DateTime(2026, 9, 29))},
        'b': {'outcome': 'eaten', 'at': ms(DateTime(2026, 9, 15))},
        'c': {'outcome': 'eaten', 'at': ms(DateTime(2026, 9, 2))},
        'd': {'outcome': 'tossed', 'at': ms(DateTime(2026, 9, 20))},
        'old': {'outcome': 'tossed', 'at': ms(DateTime(2026, 8, 1))},
      }, now: now);
      expect(s.eaten, 3);
      expect(s.tossed, 1);
      expect(s.usedPercent, 75);
      expect(s.text, '3 eaten, 1 thrown out');
    });

    test('skips junk and copes with nothing', () {
      expect(WasteSummary.fromHistory(null, now: now).isEmpty, isTrue);
      final s = WasteSummary.fromHistory({
        'x': 'oops',
        'y': {'outcome': 'eaten'},
        'z': {'outcome': 'lost', 'at': ms(now)},
      }, now: now);
      expect(s.isEmpty, isTrue);
      expect(s.usedPercent, 100);
    });

    test('history entry keeps what the summary needs', () {
      const milk = InventoryItem(
        key: 'm',
        name: 'Milk',
        expiration: '2026-09-20',
        type: 'barcode',
      );
      final e = historyEntry(milk, ItemOutcome.tossed, at: 123);
      expect(e['name'], 'Milk');
      expect(e['outcome'], 'tossed');
      expect(e['expiration'], '2026-09-20');
      expect(e['at'], 123);
    });
  });

  group('Inventory-Screen', () {
    const milk = InventoryItem(
      key: 'm',
      name: 'Milk',
      expiration: '2026-09-20',
      type: 'barcode',
    );

    Future<List<String>> pump(
      WidgetTester tester, {
      WasteSummary? waste,
    }) async {
      final tossed = <String>[];
      tester.view.physicalSize = const Size(430, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FridgeView(
              items: const [milk],
              now: DateTime(2026, 9, 10),
              showSignOut: false,
              waste: waste,
              onEaten: (_) {},
              onTossed: (item) => tossed.add(item.name),
              onDelete: (_) {},
              onUpdate: (_, _) {},
              onAddItem: () {},
            ),
          ),
        ),
      );
      return tossed;
    }

    testWidgets('"Threw it out" is in the item menu', (tester) async {
      final tossed = await pump(tester);
      await tester.tap(find.byKey(const Key('menu_m')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tossed_m')));
      await tester.pumpAndSettle();
      expect(tossed, ['Milk']);
    });

    testWidgets('shows the waste summary when there is history', (
      tester,
    ) async {
      await pump(tester, waste: const WasteSummary(eaten: 12, tossed: 3));
      expect(
        find.bySemanticsLabel('Last 30 days: 12 eaten, 3 thrown out. 80% used'),
        findsOneWidget,
      );
    });

    testWidgets('no summary before anything is finished', (tester) async {
      await pump(tester, waste: const WasteSummary(eaten: 0, tossed: 0));
      expect(find.byKey(const Key('waste_summary')), findsNothing);
    });
  });
}
