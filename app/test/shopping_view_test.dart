import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/shopping_list_screen.dart';
import 'package:smart_fridge/utils/inventory.dart';
import 'package:smart_fridge/utils/shopping.dart';

final today = DateTime(2026, 9, 10);

const milk = InventoryItem(key: 'm', name: 'Milk', expiration: '2026-09-08');
const eggs = InventoryItem(
  key: 'e',
  name: 'Eggs',
  expiration: '2026-10-30',
  fullness: '🌒 1/4',
);
const cheese = InventoryItem(
  key: 'c',
  name: 'Cheese',
  expiration: '2026-10-30',
);

void main() {
  group('cartFromSnapshot', () {
    test('reads names and the bought flag, skipping broken rows', () {
      final cart = cartFromSnapshot({
        'a': {'name': 'Oranges'},
        'b': {'name': 'Bread', 'bought': true},
        'c': {'name': '  '},
        'd': 'oops',
      });
      expect(cart.map((c) => '${c.name}:${c.bought}'), [
        'Oranges:false',
        'Bread:true',
      ]);
      expect(cartFromSnapshot(null), isEmpty);
    });
  });

  group('rebuySuggestions', () {
    test('expired and low items, not fresh full ones', () {
      final r = rebuySuggestions([cheese, eggs, milk], const [], now: today);
      expect(r.map((x) => '${x.item.name}:${x.reason.label}'), [
        'Milk:Expired',
        'Eggs:Running low',
      ]);
    });

    test('leaves out what is already on the list, and repeats', () {
      final r = rebuySuggestions(
        [milk, milk, eggs],
        const [CartEntry(key: '1', name: 'milk')],
        now: today,
      );
      expect(r.map((x) => x.item.name), ['Eggs']);
    });
  });

  group('ShoppingView', () {
    late List<String> added;
    late List<String> toggled;
    late List<String> removed;

    Future<void> pump(WidgetTester tester, List<CartEntry> cart) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      added = [];
      toggled = [];
      removed = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShoppingView(
              items: const [milk, eggs, cheese],
              cart: cart,
              now: today,
              onAdd: added.add,
              onToggle: (e) => toggled.add(e.key),
              onRemove: (e) => removed.add(e.key),
            ),
          ),
        ),
      );
    }

    testWidgets('empty list says what to do', (tester) async {
      await pump(tester, const []);
      expect(find.text('Your list is empty'), findsOneWidget);
      expect(find.text('Nothing to buy yet'), findsOneWidget);
    });

    testWidgets('typing a name and tapping add puts it on the list', (
      tester,
    ) async {
      await pump(tester, const []);
      await tester.enterText(
        find.byKey(const Key('shopping_field')),
        ' Bread ',
      );
      await tester.tap(find.byKey(const Key('shopping_add')));
      await tester.pump();
      expect(added, ['Bread']);
    });

    testWidgets('an item already on the list is not added twice', (
      tester,
    ) async {
      await pump(tester, const [CartEntry(key: '1', name: 'Bread')]);
      await tester.enterText(find.byKey(const Key('shopping_field')), 'bread');
      await tester.tap(find.byKey(const Key('shopping_add')));
      await tester.pump();
      expect(added, isEmpty);
      expect(find.text('bread is already on your list'), findsOneWidget);
    });

    testWidgets('Buy again adds a fridge item', (tester) async {
      await pump(tester, const []);
      await tester.tap(find.byKey(const ValueKey('rebuy_m')));
      await tester.pump();
      expect(added, ['Milk']);
    });

    testWidgets('to buy and picked up are separate, with counts', (
      tester,
    ) async {
      await pump(tester, const [
        CartEntry(key: '1', name: 'Oranges'),
        CartEntry(key: '2', name: 'Bread', bought: true),
      ]);
      expect(find.text('1 to buy, 1 picked up'), findsOneWidget);
      expect(find.text('To buy'), findsOneWidget);
      expect(find.text('Picked up'), findsOneWidget);

      await tester.tap(find.text('Oranges'));
      expect(toggled, ['1']);
      await tester.tap(find.byKey(const Key('cart_remove_1')));
      expect(removed, ['1']);
      await tester.tap(find.byKey(const Key('shopping_clear')));
      expect(removed, ['1', '2']);
    });
  });
}
