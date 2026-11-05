import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/invite_code.dart';

void main() {
  group('generateInviteCode', () {
    test('is 6 characters from the easy-to-read alphabet', () {
      final r = Random(1);
      for (var i = 0; i < 200; i++) {
        final code = generateInviteCode(r);
        expect(code.length, kInviteLength);
        expect(normalizeInviteCode(code), code);
      }
    });

    test('never uses look-alike characters', () {
      for (final ch in ['0', 'O', '1', 'I', 'L']) {
        expect(kInviteAlphabet.contains(ch), isFalse, reason: ch);
      }
    });
  });

  group('normalizeInviteCode', () {
    test('ignores case, spaces and dashes', () {
      expect(normalizeInviteCode(' k7r m2q '), 'K7RM2Q');
      expect(normalizeInviteCode('k7r-m2q'), 'K7RM2Q');
    });

    test('rejects the wrong length', () {
      expect(normalizeInviteCode('K7RM2'), isNull);
      expect(normalizeInviteCode('K7RM2QQ'), isNull);
      expect(normalizeInviteCode(''), isNull);
    });

    test('rejects characters a code never has', () {
      expect(normalizeInviteCode('K7RM2O'), isNull);
      expect(normalizeInviteCode('K7R/2Q'), isNull);
    });
  });

  test('formatInviteCode splits it in two', () {
    expect(formatInviteCode('K7RM2Q'), 'K7R M2Q');
  });
}
