import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/inventory.dart';

final today = DateTime(2026, 9, 10);

InventoryItem item(
  String name,
  String expiration, {
  String type = 'barcode',
  String fullness = '🌕 Full',
}) => InventoryItem(
  key: name.toLowerCase(),
  name: name,
  expiration: expiration,
  type: type,
  fullness: fullness,
);

void main() {
  group('itemsFromSnapshot', () {
    test('returns nothing for an empty fridge', () {
      expect(itemsFromSnapshot(null), isEmpty);
    });

    test('reads rows and keeps their database keys', () {
      final items = itemsFromSnapshot({
        '-Nx1': {'name': 'Milk', 'expiration': '2026-09-20', 'type': 'barcode'},
      });
      expect(items.single.key, '-Nx1');
      expect(items.single.name, 'Milk');
      expect(items.single.daysLeft(now: today), 10);
    });

    test('skips malformed rows instead of crashing', () {
      final items = itemsFromSnapshot({
        'a': 'not a map',
        'b': {'name': 'Eggs', 'expiration': '2026-09-15'},
      });
      expect(items.map((i) => i.name), ['Eggs']);
    });

    test('fills in a missing name and fullness', () {
      final items = itemsFromSnapshot({
        'a': {'expiration': '2026-09-15'},
      });
      expect(items.single.name, 'Unnamed item');
      expect(items.single.fullness, '🌕 Full');
    });
  });

  group('sortBySoonest', () {
    test('README: Spinach (09/12) is listed above Cheese (10/01)', () {
      final sorted = sortBySoonest([
        item('Cheese', '2026-10-01'),
        item('Spinach', '2026-09-12'),
      ], now: today);
      expect(sorted.map((i) => i.name), ['Spinach', 'Cheese']);
    });

    test('puts items with no date last', () {
      final sorted = sortBySoonest([
        item('Mystery', ''),
        item('Milk', '2026-09-20'),
      ], now: today);
      expect(sorted.map((i) => i.name), ['Milk', 'Mystery']);
    });

    test('breaks ties by name so the order is stable', () {
      final sorted = sortBySoonest([
        item('Yogurt', '2026-09-12'),
        item('Apples', '2026-09-12'),
      ], now: today);
      expect(sorted.map((i) => i.name), ['Apples', 'Yogurt']);
    });
  });

  group('needsAttention', () {
    test('is true when expired, expiring soon, or undated', () {
      expect(item('A', '2026-09-01').needsAttention(now: today), isTrue);
      expect(item('B', '2026-09-13').needsAttention(now: today), isTrue);
      expect(item('C', '').needsAttention(now: today), isTrue);
    });

    test('is false when comfortably in date', () {
      expect(item('D', '2026-09-20').needsAttention(now: today), isFalse);
    });
  });

  group('applySearchAndFilter', () {
    final items = [
      item('Greek Yogurt', '2026-09-11'),
      item('Baby Spinach', '2026-09-12', type: 'produce'),
      item('Pizza', '2026-09-13', type: 'leftovers'),
    ];

    test('search ignores case', () {
      final result = applySearchAndFilter(items, query: 'yog');
      expect(result.map((i) => i.name), ['Greek Yogurt']);
    });

    test('filters by type', () {
      expect(
        applySearchAndFilter(
          items,
          filter: InventoryFilter.produce,
        ).map((i) => i.name),
        ['Baby Spinach'],
      );
      expect(
        applySearchAndFilter(
          items,
          filter: InventoryFilter.packaged,
        ).map((i) => i.name),
        ['Greek Yogurt'],
      );
    });

    test('combines search and filter', () {
      expect(
        applySearchAndFilter(
          items,
          query: 'pizza',
          filter: InventoryFilter.produce,
        ),
        isEmpty,
      );
    });
  });

  group('InventorySummary', () {
    test('counts totals, items needing attention and the fresh score', () {
      final summary = InventorySummary.of([
        item('A', '2026-09-11'),
        item('B', '2026-09-30'),
        item('C', '2026-10-30'),
        item('D', '2026-11-30'),
      ], now: today);
      expect(summary.total, 4);
      expect(summary.expiringSoon, 1);
      expect(summary.freshPercent, 75);
    });

    test('an empty fridge is 100% fresh', () {
      expect(InventorySummary.of(const []).freshPercent, 100);
    });
  });

  group('fullness', () {
    test('maps the moon labels to a level', () {
      expect(item('A', '', fullness: '🌕 Full').fullnessLevel, 1.0);
      expect(item('A', '', fullness: '🌓 1/2').fullnessLevel, 0.5);
      expect(item('A', '', fullness: '🌒 1/4').fullnessLevel, 0.25);
    });

    test('drops the emoji for display', () {
      expect(item('A', '', fullness: '🌔 3/4').fullnessText, '3/4');
    });
  });

  group('expiryPillText', () {
    test('matches the mockup wording', () {
      expect(expiryPillText(0), 'Today!');
      expect(expiryPillText(1), 'Tomorrow');
      expect(expiryPillText(2), '2 days');
      expect(expiryPillText(-1), 'Expired');
      expect(expiryPillText(null), 'No date');
    });
  });
}
