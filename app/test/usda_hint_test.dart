import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/fridge_screen.dart';
import 'package:smart_fridge/utils/food_keeper.dart';
import 'package:smart_fridge/utils/inventory.dart';

final today = DateTime(2026, 11, 19);

const keeper = FoodKeeper([
  FoodKeeperEntry(name: 'Strawberries', minDays: 3, maxDays: 5),
]);

const berries = InventoryItem(
  key: 'b',
  name: 'Strawberries',
  expiration: '2026-11-25',
);
const undated = InventoryItem(key: 'u', name: 'Strawberries', expiration: '');
const rock = InventoryItem(key: 'r', name: 'Mystery', expiration: '');

void main() {
  final updates = <(InventoryItem, Map<String, Object?>)>[];

  setUp(updates.clear);

  Future<void> pump(
    WidgetTester tester,
    List<InventoryItem> items, {
    FoodKeeper? foodKeeper = keeper,
  }) async {
    tester.view.physicalSize = const Size(430, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FridgeView(
            items: items,
            now: today,
            foodKeeper: foodKeeper,
            onEaten: (_) {},
            onDelete: (_) {},
            onUpdate: (item, changes) => updates.add((item, changes)),
            onAddItem: () {},
          ),
        ),
      ),
    );
  }

  testWidgets('a matching item shows how long it keeps', (tester) async {
    await pump(tester, [berries]);
    expect(
      find.text('Keeps 3–5 days in the fridge (USDA)'),
      findsOneWidget,
    );
    // It has a date, so no suggestion chip.
    expect(find.byKey(const Key('usda_use_b')), findsNothing);
  });

  testWidgets('an item that is not in the table shows no line', (tester) async {
    await pump(tester, [rock]);
    expect(find.textContaining('(USDA)'), findsNothing);
  });

  testWidgets('no line while the table is not loaded', (tester) async {
    await pump(tester, [berries], foodKeeper: null);
    expect(find.textContaining('(USDA)'), findsNothing);
  });

  testWidgets('tapping the chip saves the suggested date', (tester) async {
    await pump(tester, [undated]);
    expect(find.text('Use Nov 22 (USDA)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('usda_use_u')));
    await tester.pump();

    expect(updates, hasLength(1));
    expect(updates.single.$1.key, 'u');
    expect(updates.single.$2, {'expiration': '2026-11-22'});
  });
}
