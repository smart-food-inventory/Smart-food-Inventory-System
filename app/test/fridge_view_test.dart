import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/fridge_screen.dart';
import 'package:smart_fridge/utils/inventory.dart';

final today = DateTime(2026, 9, 10);

void main() {
  final eaten = <String>[];
  final deleted = <String>[];
  var addTaps = 0;

  setUp(() {
    eaten.clear();
    deleted.clear();
    addTaps = 0;
  });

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
            onEaten: (item) => eaten.add(item.name),
            onDelete: (item) => deleted.add(item.name),
            onUpdate: (_, _) {},
            onAddItem: () => addTaps++,
          ),
        ),
      ),
    );
  }

  const milk = InventoryItem(
    key: 'm',
    name: 'Milk',
    expiration: '2026-09-20',
    type: 'barcode',
  );
  const spinach = InventoryItem(
    key: 's',
    name: 'Spinach',
    expiration: '2026-09-12',
    type: 'produce',
  );
  const cheese = InventoryItem(
    key: 'c',
    name: 'Cheese',
    expiration: '2026-10-01',
    type: 'barcode',
  );
  const eggs = InventoryItem(
    key: 'e',
    name: 'Eggs',
    expiration: '2026-09-25',
    type: 'barcode',
  );

  testWidgets('README: Milk shows "expires in 10 days"', (tester) async {
    await pump(tester, [milk]);
    expect(find.textContaining('Expires in 10 days'), findsOneWidget);
  });

  testWidgets('README: Spinach is listed above Cheese', (tester) async {
    await pump(tester, [cheese, spinach]);
    final spinachY = tester.getTopLeft(find.text('Spinach')).dy;
    final cheeseY = tester.getTopLeft(find.text('Cheese')).dy;
    expect(spinachY, lessThan(cheeseY));
  });

  testWidgets('README: tapping "Eaten" on Eggs removes Eggs', (tester) async {
    await pump(tester, [eggs, milk]);
    await tester.tap(find.byKey(const Key('eaten_e')));
    expect(eaten, ['Eggs']);
  });

  testWidgets('splits items into Needs Attention and Fresh & Stocked', (
    tester,
  ) async {
    await pump(tester, [spinach, cheese]);
    expect(find.text('Needs Attention'), findsOneWidget);
    expect(find.text('Fresh & Stocked'), findsOneWidget);
    final headerY = tester.getTopLeft(find.text('Fresh & Stocked')).dy;
    expect(tester.getTopLeft(find.text('Spinach')).dy, lessThan(headerY));
    expect(tester.getTopLeft(find.text('Cheese')).dy, greaterThan(headerY));
  });

  testWidgets('stat cards count the inventory', (tester) async {
    await pump(tester, [spinach, cheese, milk, eggs]);
    expect(
      find.descendant(
        of: find.byKey(const Key('stat_total')),
        matching: find.text('4'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('stat_expiring')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('stat_fresh')),
        matching: find.text('75%'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('search narrows the list', (tester) async {
    await pump(tester, [spinach, cheese, milk]);
    await tester.enterText(find.byKey(const Key('fridge_search')), 'chee');
    await tester.pump();
    expect(find.text('Cheese'), findsOneWidget);
    expect(find.text('Spinach'), findsNothing);
    expect(find.text('Milk'), findsNothing);
  });

  testWidgets('filter chips show counts and filter by type', (tester) async {
    await pump(tester, [spinach, cheese, milk]);
    expect(find.text('Produce (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('filter_produce')));
    await tester.pump();
    // Its card, plus its bar in the produce chart.
    expect(find.text('Spinach'), findsNWidgets(2));
    expect(find.byKey(const Key('produce_chart')), findsOneWidget);
    expect(find.text('Cheese'), findsNothing);
  });

  testWidgets('an undated item says "Needs date" and is not called expired', (
    tester,
  ) async {
    await pump(tester, [
      const InventoryItem(key: 'x', name: 'Soup', expiration: ''),
    ]);
    expect(find.textContaining('Needs date'), findsOneWidget);
    expect(find.text('Expired'), findsNothing);
  });

  testWidgets('empty fridge offers to add an item', (tester) async {
    await pump(tester, const []);
    expect(find.text('Your fridge is empty'), findsOneWidget);
    await tester.tap(find.byKey(const Key('fridge_add_button')));
    expect(addTaps, 1);
  });

  testWidgets('delete from the menu', (tester) async {
    await pump(tester, [milk]);
    await tester.tap(find.byKey(const Key('menu_m')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete (added by mistake)'));
    await tester.pumpAndSettle();
    expect(deleted, ['Milk']);
  });
}
