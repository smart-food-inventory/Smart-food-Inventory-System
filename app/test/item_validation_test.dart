import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/item_validation.dart';

// README sad paths use "today is 09/10/2026".
final today = DateTime(2026, 9, 10);

void main() {
  group('validateNewItem', () {
    test('README: empty name shows "Please enter an item name"', () {
      expect(
        validateNewItem(name: '', expiration: today, now: today),
        'Please enter an item name',
      );
    });

    test('a name of only spaces counts as empty', () {
      expect(
        validateNewItem(name: '   ', expiration: today, now: today),
        kEnterItemName,
      );
    });

    test('README: no date shows "Please select an expiration date"', () {
      expect(
        validateNewItem(name: 'Bread', expiration: null, now: today),
        'Please select an expiration date',
      );
    });

    test(
      'README: 09/01/2026 shows "Expiration date cannot be in the past"',
      () {
        expect(
          validateNewItem(
            name: 'Bread',
            expiration: DateTime(2026, 9, 1),
            now: today,
          ),
          'Expiration date cannot be in the past',
        );
      },
    );

    test('README: Apples on 09/17/2026 is valid', () {
      expect(
        validateNewItem(
          name: 'Apples',
          expiration: DateTime(2026, 9, 17),
          now: today,
        ),
        isNull,
      );
    });

    test('expiring today is still valid, whatever the time of day', () {
      expect(
        validateNewItem(
          name: 'Milk',
          expiration: DateTime(2026, 9, 10),
          now: DateTime(2026, 9, 10, 23, 59),
        ),
        isNull,
      );
    });

    test('name is checked before the date', () {
      expect(
        validateNewItem(name: '', expiration: null, now: today),
        kEnterItemName,
      );
    });
  });

  group('date formats', () {
    test('isoDate matches the stored format', () {
      expect(isoDate(DateTime(2026, 9, 7)), '2026-09-07');
    });

    test('displayDate matches the README format', () {
      expect(displayDate(DateTime(2026, 9, 17)), '09/17/2026');
    });
  });
}
