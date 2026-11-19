import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/date_suggestion.dart';
import 'package:smart_fridge/utils/food_keeper.dart';

void main() {
  late FoodKeeper keeper;

  setUpAll(() {
    keeper = FoodKeeper.fromJson(
      File('assets/foodkeeper_fridge.json').readAsStringSync(),
    );
  });

  final addedAt = DateTime(2026, 11, 19, 15, 30);

  test('exact match uses the shortest fridge time and the day added', () {
    final s = suggestExpiry(
      name: 'Strawberries',
      addedAt: addedAt,
      keeper: keeper,
    );
    expect(s, isNotNull);
    expect(s!.entry.name, 'Strawberries');
    expect(s.date, DateTime(2026, 11, 21));
    expect(s.label, 'USDA: 2–3 days in the fridge');
  });

  test('partial word match: Greek yogurt uses the Yogurt row', () {
    final s = suggestExpiry(
      name: 'Greek yogurt',
      addedAt: addedAt,
      keeper: keeper,
    );
    expect(s!.entry.name, 'Yogurt');
    expect(s.date, DateTime(2026, 11, 26));
    expect(s.label, 'USDA: 7–14 days in the fridge');
  });

  test('matching ignores case', () {
    final s = suggestExpiry(
      name: 'GREEK YOGURT',
      addedAt: addedAt,
      keeper: keeper,
    );
    expect(s?.entry.name, 'Yogurt');
  });

  test('no match gives null', () {
    expect(
      suggestExpiry(name: 'Mystery jar', addedAt: addedAt, keeper: keeper),
      isNull,
    );
    expect(
      suggestExpiry(name: '', addedAt: addedAt, keeper: keeper),
      isNull,
    );
  });

  test('the date rolls over into the next month', () {
    final s = suggestExpiry(
      name: 'Yogurt',
      addedAt: DateTime(2026, 11, 25),
      keeper: keeper,
    );
    expect(s!.date, DateTime(2026, 12, 2));
  });

  test('range text: ranges, single values and singular day', () {
    expect(fridgeDaysText(5, 7), '5–7 days');
    expect(fridgeDaysText(3, 3), '3 days');
    expect(fridgeDaysText(1, 1), '1 day');
    expect(fridgeDaysText(30, 60), '30–60 days');
  });

  test('label says after opening or cooking when the row counts from it', () {
    const opened = FoodKeeper([
      FoodKeeperEntry(name: 'Salsa', minDays: 4, maxDays: 5, from: 'o'),
    ]);
    final s = suggestExpiry(name: 'Salsa', addedAt: addedAt, keeper: opened);
    expect(s!.label, 'USDA: 4–5 days in the fridge after opening');
  });

  test('longest match wins: Cream cheese beats Cheese', () {
    // Cheese is listed first on purpose, so list order can't explain it.
    const custom = FoodKeeper([
      FoodKeeperEntry(name: 'Cheese', minDays: 21, maxDays: 28),
      FoodKeeperEntry(name: 'Cream cheese', minDays: 14, maxDays: 14),
    ]);
    final s = suggestExpiry(
      name: 'Cream cheese',
      addedAt: addedAt,
      keeper: custom,
    );
    expect(s!.entry.name, 'Cream cheese');
    expect(s.date, DateTime(2026, 12, 3));
    expect(s.label, 'USDA: 14 days in the fridge');
  });

  test('longest match wins against the bundled table', () {
    final s = suggestExpiry(
      name: 'Cream cheese',
      addedAt: addedAt,
      keeper: keeper,
    );
    expect(s!.entry.name, 'Cream cheese');
  });
}
