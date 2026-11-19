import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/food_keeper.dart';

void main() {
  late FoodKeeper keeper;

  setUpAll(() {
    keeper = FoodKeeper.fromJson(
      File('assets/foodkeeper_fridge.json').readAsStringSync(),
    );
  });

  test('the bundled USDA table loads', () {
    expect(keeper.entries.length, greaterThan(400));
  });

  test('matches common items', () {
    expect(keeper.match('Greek Yogurt')?.name, 'Yogurt');
    expect(keeper.match('Eggs')?.subtitle, 'in shell');
    expect(keeper.match('Strawberries')?.name, 'Strawberries');
    expect(keeper.match('Romaine lettuce')?.subtitle, 'iceberg, romaine');
    expect(keeper.match('Chicken breast')?.name, 'Chicken parts');
    expect(keeper.match('Ground beef')?.subtitle, 'ground');
  });

  test('does not read whole milk as canned milk', () {
    expect(keeper.match('Whole Milk'), isNull);
    expect(keeper.match('Evaporated canned milk')?.name, 'Milk');
  });

  test('no match for unrelated names', () {
    expect(keeper.match(''), isNull);
    expect(keeper.match('Mystery jar'), isNull);
  });

  test('perishable: meat, dairy, eggs, cooked food, leftovers', () {
    expect(keeper.isPerishable('Chicken breast'), isTrue);
    expect(keeper.isPerishable('Greek Yogurt'), isTrue);
    expect(keeper.isPerishable('Eggs'), isTrue);
    expect(keeper.isPerishable('Whole Milk'), isTrue); // fallback word
    expect(keeper.isPerishable('Pizza', type: 'leftovers'), isTrue);
  });

  test('not perishable: whole produce and condiments', () {
    expect(keeper.isPerishable('Apples'), isFalse);
    expect(keeper.isPerishable('Mustard'), isFalse);
    expect(keeper.isPerishable('Mystery jar'), isFalse);
  });

  test('storage text', () {
    const e = FoodKeeperEntry(name: 'Yogurt', minDays: 7, maxDays: 14);
    expect(e.keepsText, 'Keeps 7–14 days in the fridge');
    const cooked = FoodKeeperEntry(
      name: 'Leftovers',
      minDays: 3,
      maxDays: 4,
      from: 'd',
    );
    expect(cooked.keepsText, 'Keeps 3–4 days in the fridge after cooking');
    const long = FoodKeeperEntry(name: 'Butter', minDays: 30, maxDays: 60);
    expect(long.keepsText, 'Keeps 30 days to 2 months in the fridge');
  });

  test('plural words are matched', () {
    expect(foodWords('Strawberries Tomatoes Peaches Eggs'), [
      'strawberry',
      'tomato',
      'peach',
      'egg',
    ]);
  });
}
