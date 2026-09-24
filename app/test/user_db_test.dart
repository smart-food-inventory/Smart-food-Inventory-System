import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/services/user_db.dart';

void main() {
  group('userPath', () {
    test('puts data under the user id', () {
      expect(userPath('abc123', 'fridge_items'), 'users/abc123/fridge_items');
    });

    test('keeps nested item keys', () {
      expect(
        userPath('abc123', 'fridge_items/-Nx1'),
        'users/abc123/fridge_items/-Nx1',
      );
    });

    test('gives two users different paths', () {
      expect(
        userPath('userA', 'shopping_cart'),
        isNot(userPath('userB', 'shopping_cart')),
      );
    });
  });
}
