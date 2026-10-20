import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/expiry.dart';

// A fixed "today" so these tests do not change meaning tomorrow.
final today = DateTime(2026, 9, 10);

void main() {
  group('daysUntilExpiry', () {
    test('counts whole days to a future date', () {
      expect(daysUntilExpiry('2026-09-20', now: today), 10);
    });

    test('returns 0 on the expiry date itself', () {
      expect(daysUntilExpiry('2026-09-10', now: today), 0);
    });

    test('returns a negative count once expired', () {
      expect(daysUntilExpiry('2026-09-01', now: today), -9);
    });

    test('ignores the time of day', () {
      final lateEvening = DateTime(2026, 9, 10, 23, 59);
      expect(daysUntilExpiry('2026-09-11', now: lateEvening), 1);
    });

    test('crosses month boundaries', () {
      expect(daysUntilExpiry('2026-10-01', now: today), 21);
    });

    test('crosses year boundaries', () {
      expect(daysUntilExpiry('2027-01-01', now: DateTime(2026, 12, 25)), 7);
    });

    test('handles a leap day', () {
      expect(daysUntilExpiry('2028-03-01', now: DateTime(2028, 2, 28)), 2);
    });

    test('returns null for an empty or missing date', () {
      expect(daysUntilExpiry(''), isNull);
      expect(daysUntilExpiry(null), isNull);
    });

    test('returns null rather than throwing on unparseable input', () {
      expect(daysUntilExpiry('not a date', now: today), isNull);
      expect(daysUntilExpiry('09/20/2026', now: today), isNull);
    });
  });

  group('expirySortKey', () {
    test('orders soonest expiry first', () {
      final items = ['2026-10-01', '2026-09-12', '2026-09-20'];
      items.sort(
        (a, b) => expirySortKey(
          a,
          now: today,
        ).compareTo(expirySortKey(b, now: today)),
      );
      expect(items, ['2026-09-12', '2026-09-20', '2026-10-01']);
    });

    test('sorts items with no usable date last', () {
      final items = ['', '2026-09-12', 'garbage', '2026-09-11'];
      items.sort(
        (a, b) => expirySortKey(
          a,
          now: today,
        ).compareTo(expirySortKey(b, now: today)),
      );
      expect(items.take(2).toList(), ['2026-09-11', '2026-09-12']);
    });
  });

  group('expiryColor', () {
    test('red once expired or expiring today', () {
      expect(expiryColor(0), Colors.red);
      expect(expiryColor(-3), Colors.red);
    });

    test('orange inside the expiring-soon window', () {
      expect(expiryColor(1), Colors.orange);
      expect(expiryColor(kExpiringSoonDays), Colors.orange);
    });

    test('green beyond the expiring-soon window', () {
      expect(expiryColor(kExpiringSoonDays + 1), Colors.green);
      expect(expiryColor(30), Colors.green);
    });

    test('grey, not red, when the date is unknown', () {
      expect(expiryColor(null), Colors.grey);
    });
  });

  group('expiryLabel', () {
    test('pluralises correctly', () {
      expect(expiryLabel(10), 'Expires in 10 days');
      expect(expiryLabel(1), 'Expires in 1 day');
    });

    test('names today and the past explicitly', () {
      expect(expiryLabel(0), 'Expires today');
      expect(expiryLabel(-1), 'Expired');
    });

    test('prompts for a date when unknown', () {
      expect(expiryLabel(null), 'Needs date');
    });
  });
}
