import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/climate.dart';
import 'package:smart_fridge/utils/climate_series.dart';

final noon = DateTime(2026, 11, 12, 12);

SeriesPoint at(int minutesAgo, double v) =>
    SeriesPoint(noon.subtract(Duration(minutes: minutesAgo)), v);

void main() {
  group('series from windows', () {
    test('temperature is in °F, humidity in %', () {
      final w = [
        ClimateWindow(
          start: noon,
          avgC: 0,
          maxC: 1,
          minC: -1,
          humidity: 44,
        ),
      ];
      expect(temperatureSeries(w).single.value, 32);
      expect(humiditySeries(w).single.value, 44);
      expect(temperatureSeries(w).single.time, noon);
    });
  });

  group('pointsInRange', () {
    final points = [
      at(8 * 24 * 60, 1), // 8 days ago
      at(3 * 24 * 60, 2), // 3 days ago
      at(25 * 60, 3), // 25 hours ago
      at(60, 4),
      at(0, 5),
    ];

    test('24 hours', () {
      final p = pointsInRange(points, ClimateRange.day, noon);
      expect(p.map((x) => x.value), [4, 5]);
    });

    test('7 days', () {
      final p = pointsInRange(points, ClimateRange.week, noon);
      expect(p.map((x) => x.value), [2, 3, 4, 5]);
    });

    test('drops points from the future and sorts oldest first', () {
      final p = pointsInRange(
        [at(-30, 9), at(10, 2), at(50, 1)],
        ClimateRange.day,
        noon,
      );
      expect(p.map((x) => x.value), [1, 2]);
    });

    test('nothing in range', () {
      expect(pointsInRange([at(9 * 24 * 60, 1)], ClimateRange.week, noon), []);
    });
  });

  group('splitAtGaps', () {
    test('no data, no segments', () {
      expect(splitAtGaps([]), isEmpty);
    });

    test('30-minute points stay in one line', () {
      final s = splitAtGaps([at(90, 1), at(60, 2), at(30, 3), at(0, 4)]);
      expect(s, hasLength(1));
      expect(s.single, hasLength(4));
    });

    test('exactly 1 hour is not a gap, more than 1 hour is', () {
      expect(splitAtGaps([at(60, 1), at(0, 2)]), hasLength(1));
      expect(splitAtGaps([at(61, 1), at(0, 2)]), hasLength(2));
    });

    test('a long outage splits the line in two', () {
      final s = splitAtGaps([at(400, 1), at(370, 2), at(60, 3), at(30, 4)]);
      expect(s.map((x) => x.map((p) => p.value).toList()), [
        [1, 2],
        [3, 4],
      ]);
    });
  });

  group('statsOf', () {
    test('empty has no stats', () {
      expect(statsOf([]), isNull);
    });

    test('min, avg, max', () {
      final s = statsOf([at(30, 36), at(20, 38), at(10, 40), at(0, 38)])!;
      expect(s.min, 36);
      expect(s.max, 40);
      expect(s.avg, 38);
    });

    test('one point', () {
      final s = statsOf([at(0, 41.5)])!;
      expect([s.min, s.avg, s.max], [41.5, 41.5, 41.5]);
    });
  });

  group('downsample', () {
    test('short lists are left alone', () {
      final p = [at(30, 1), at(0, 2)];
      expect(downsample(p, 10), same(p));
    });

    test('long lists are averaged into buckets', () {
      final p = [for (var m = 999; m >= 0; m--) at(m, m.isEven ? 1 : 3)];
      final d = downsample(p, 100);
      expect(d.length, lessThanOrEqualTo(100));
      expect(d.length, greaterThan(50));
      expect(statsOf(d)!.avg, closeTo(2, 0.1));
      for (var i = 1; i < d.length; i++) {
        expect(d[i].time.isAfter(d[i - 1].time), isTrue);
      }
    });

    test('a gap stays a gap', () {
      final p = [
        for (var m = 3000; m >= 2000; m--) at(m, 1),
        for (var m = 100; m >= 0; m--) at(m, 2),
      ];
      final segments = splitAtGaps(downsample(p, 200));
      expect(segments, hasLength(2));
    });
  });

  group('niceScale', () {
    test('fridge range with the 40°F line', () {
      final s = niceScale(36.2, 40);
      expect(s.ticks, [36, 37, 38, 39, 40]);
    });

    test('wider range uses round steps', () {
      expect(niceScale(30, 45).ticks, [30, 35, 40, 45]);
    });

    test('covers the data and has 3 to 6 ticks', () {
      for (final range in [
        (35.3, 41.8),
        (36.0, 52.5),
        (0.4, 7.9),
        (20.0, 80.0),
      ]) {
        final s = niceScale(range.$1, range.$2);
        expect(s.min, lessThanOrEqualTo(range.$1));
        expect(s.max, greaterThanOrEqualTo(range.$2));
        expect(s.ticks.length, inInclusiveRange(3, 6));
      }
    });

    test('humidity from 0 to 100', () {
      expect(niceScale(0, 100).ticks, [0, 25, 50, 75, 100]);
    });

    test('flat data still gets an axis', () {
      expect(niceScale(40, 40).ticks, [39, 39.5, 40, 40.5, 41]);
    });

    test('never below 0 or above the cap when asked', () {
      final low = niceScale(-5, 3, floorAtZero: true);
      expect(low.min, 0);
      final high = niceScale(92, 99.5, floorAtZero: true, capAt: 100);
      expect(high.max, 100);
    });

    test('ticks have no floating point noise', () {
      expect(niceScale(0, 0.6).ticks, [0, 0.2, 0.4, 0.6]);
    });
  });

  group('time axis', () {
    test('labels', () {
      expect(hourLabel(DateTime(2026, 1, 1, 0)), '12 AM');
      expect(hourLabel(DateTime(2026, 1, 1, 6)), '6 AM');
      expect(hourLabel(DateTime(2026, 1, 1, 12)), '12 PM');
      expect(hourLabel(DateTime(2026, 1, 1, 18)), '6 PM');
      expect(clockLabel(DateTime(2026, 1, 1, 15, 5)), '3:05 PM');
      expect(clockLabel(DateTime(2026, 1, 1, 0, 30)), '12:30 AM');
    });

    test('24 hours: every 6 hours', () {
      final ticks = timeTicks(
        ClimateRange.day,
        DateTime(2026, 11, 11, 13, 15),
        DateTime(2026, 11, 12, 13, 15),
      );
      expect(ticks.map((t) => t.label), ['6 PM', '12 AM', '6 AM', '12 PM']);
      expect(ticks.first.time, DateTime(2026, 11, 11, 18));
    });

    test('24 hours: a tick exactly at the start is kept', () {
      final ticks = timeTicks(
        ClimateRange.day,
        DateTime(2026, 11, 11, 12),
        DateTime(2026, 11, 12, 12),
      );
      expect(ticks.map((t) => t.label), [
        '12 PM',
        '6 PM',
        '12 AM',
        '6 AM',
        '12 PM',
      ]);
    });

    test('7 days: a weekday name at each midnight', () {
      // Midnights between Thursday noon and the Thursday noon a week later.
      final ticks = timeTicks(
        ClimateRange.week,
        DateTime(2026, 11, 5, 12),
        DateTime(2026, 11, 12, 12),
      );
      expect(ticks.map((t) => t.label), [
        'Fri',
        'Sat',
        'Sun',
        'Mon',
        'Tue',
        'Wed',
        'Thu',
      ]);
    });

    test('tooltip time', () {
      final t = DateTime(2026, 11, 12, 15, 30);
      expect(tooltipTime(ClimateRange.day, t), '3:30 PM');
      expect(tooltipTime(ClimateRange.week, t), 'Thu 3:30 PM');
    });
  });
}
