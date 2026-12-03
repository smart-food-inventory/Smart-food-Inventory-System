import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/inventory.dart';
import 'package:smart_fridge/widgets/produce_chart.dart';

final today = DateTime(2026, 12, 3, 9);

InventoryItem produce(String key, String name, String date) =>
    InventoryItem(key: key, name: name, expiration: date, type: 'produce');

Future<void> pump(WidgetTester tester, List<InventoryItem> items) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ProduceChartCard(items: items, now: today),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('hidden when there is no produce', (tester) async {
    await pump(tester, const [
      InventoryItem(key: 'm', name: 'Milk', expiration: '2026-12-10'),
    ]);
    expect(find.byKey(const Key('produce_chart')), findsNothing);
  });

  testWidgets('one bar per produce item, soonest first, with counts', (
    tester,
  ) async {
    await pump(tester, [
      produce('a', 'Apples', '2026-12-30'),
      produce('b', 'Bananas', '2026-12-05'),
      produce('s', 'Spinach', '2026-12-01'),
      const InventoryItem(key: 'm', name: 'Milk', expiration: '2026-12-04'),
    ]);
    expect(find.byKey(const Key('produce_chart')), findsOneWidget);
    expect(find.text('Fresh 1'), findsOneWidget);
    expect(find.text('Use soon 1'), findsOneWidget);
    expect(find.text('Expired 1'), findsOneWidget);
    expect(find.text('2 days'), findsOneWidget);
    expect(find.text('27 days'), findsOneWidget);
    expect(find.text('Expired'), findsOneWidget);
    expect(find.text('Milk'), findsNothing);

    final y = (String key) =>
        tester.getTopLeft(find.byKey(ValueKey('produce_bar_$key'))).dy;
    expect(y('s'), lessThan(y('b')));
    expect(y('b'), lessThan(y('a')));
  });

  testWidgets('long lists show the first rows and how many more', (
    tester,
  ) async {
    await pump(tester, [
      for (var i = 0; i < 10; i++) produce('$i', 'Item $i', '2026-12-2$i'),
    ]);
    expect(find.byType(InkWell), findsNWidgets(8));
    expect(find.text('+2 more below'), findsOneWidget);
  });

  testWidgets('items without a date are counted and labeled', (tester) async {
    await pump(tester, [produce('x', 'Herbs', '')]);
    expect(find.text('No date 1'), findsOneWidget);
    expect(find.text('No date'), findsOneWidget);
  });
}
