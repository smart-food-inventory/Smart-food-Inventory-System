import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/climate.dart';

final noon = DateTime(2026, 11, 12, 12);

/// 30-minute windows ending at [end], one per temperature (°C), oldest first.
List<ClimateWindow> windows(List<double> temps, {DateTime? end}) {
  final last = (end ?? noon).subtract(const Duration(minutes: 30));
  return [
    for (var i = 0; i < temps.length; i++)
      ClimateWindow(
        start: last.subtract(Duration(minutes: 30 * (temps.length - 1 - i))),
        avgC: temps[i],
        maxC: temps[i],
        minC: temps[i],
        humidity: 45,
        readings: 180,
      ),
  ];
}

void main() {
  _fallbackTests();
  group('reading bme/history', () {
    test('reads System 1 records, oldest first', () {
      final w = windowsFromSnapshot({
        '1794500000': {
          'ts': 1794500000,
          't': 3.2,
          'tx': 3.9,
          'tn': 2.8,
          'h': 41.5,
          'n': 180,
        },
        '1794498200': {'ts': 1794498200, 't': 3.0, 'h': 40.0},
      });
      expect(w.map((x) => x.avgC), [3.0, 3.2]);
      expect(w.last.maxC, 3.9);
      expect(w.last.readings, 180);
      expect(w.first.maxC, 3.0); // no max sent: use the average
    });

    test('skips broken records and sensor glitches', () {
      final w = windowsFromSnapshot({
        '1': 'oops',
        '2': {'ts': 2, 'h': 40},
        '3': {'ts': 3, 't': -1000, 'h': 40},
        '4': {'ts': 4, 't': 3, 'h': 140},
        '5': {'ts': 5, 't': 3, 'h': 40},
      });
      expect(w, hasLength(1));
    });

    test('°F', () {
      expect(celsiusToF(4.4), closeTo(39.9, 0.1));
      expect(celsiusToF(0), 32);
    });
  });

  group('assessFridge', () {
    test('no data', () {
      expect(assessFridge([]).status, FridgeStatus.noData);
    });

    test('cold fridge is ok', () {
      final c = assessFridge(windows([3, 3.5, 4.0]), now: noon);
      expect(c.status, FridgeStatus.ok);
      expect(c.warmTime, Duration.zero);
      expect(c.latest!.avgC, 4.0);
    });

    test('40°F exactly is still safe', () {
      expect(
        assessFridge(windows([kFridgeSafeMaxC]), now: noon).status,
        FridgeStatus.ok,
      );
    });

    test('warm now but under 2 hours', () {
      final c = assessFridge(windows([3, 6, 6, 6]), now: noon);
      expect(c.status, FridgeStatus.warm);
      expect(c.warmTime, const Duration(minutes: 90));
    });

    test('2 hours above 40°F is unsafe, even once it cools down', () {
      final c = assessFridge(windows([6, 6, 6, 6, 3, 3]), now: noon);
      expect(c.status, FridgeStatus.unsafe);
      expect(c.warmTime, const Duration(hours: 2));
    });

    test('warm spells add up over the day', () {
      final c = assessFridge(windows([6, 6, 3, 3, 6, 6, 3]), now: noon);
      expect(c.warmTime, const Duration(hours: 2));
      expect(c.status, FridgeStatus.unsafe);
    });

    test('warm spells older than a day do not count', () {
      final old = windows([
        6,
        6,
        6,
        6,
        6,
      ], end: noon.subtract(const Duration(hours: 30)));
      final c = assessFridge([
        ...old,
        ...windows([3]),
      ], now: noon);
      expect(c.status, FridgeStatus.ok);
      expect(c.warmTime, Duration.zero);
    });

    test('old one-minute records count only their minute', () {
      final start = noon.subtract(const Duration(minutes: 10));
      final minutes = [
        for (var i = 0; i < 5; i++)
          ClimateWindow(
            start: start.add(Duration(minutes: i)),
            avgC: 8,
            maxC: 8,
            minC: 8,
            humidity: 50,
          ),
      ];
      final c = assessFridge(minutes, now: noon);
      // 4 one-minute gaps, then the last record runs until now (6 min).
      expect(c.warmTime, const Duration(minutes: 10));
    });

    test('no new average for over 2 hours: sensor offline', () {
      final c = assessFridge(
        windows([3], end: noon.subtract(const Duration(hours: 3))),
        now: noon,
      );
      expect(c.status, FridgeStatus.stale);
    });
  });

  test('formatDuration', () {
    expect(formatDuration(const Duration(minutes: 45)), '45 min');
    expect(formatDuration(const Duration(hours: 2)), '2 h');
    expect(formatDuration(const Duration(minutes: 150)), '2 h 30 min');
  });

  test('formatAge', () {
    expect(formatAge(const Duration(seconds: 20)), 'just now');
    expect(formatAge(const Duration(minutes: 45)), '45 min ago');
    expect(formatAge(const Duration(minutes: 150)), '2 h 30 min ago');
    expect(
      formatAge(const Duration(hours: 47, minutes: 59)),
      '47 h 59 min ago',
    );
    expect(formatAge(const Duration(hours: 48)), '2 days ago');
    expect(formatAge(const Duration(hours: 885)), '36 days ago');
    expect(formatAge(const Duration(days: 37, hours: 5)), '37 days ago');
  });
}

void _fallbackTests() {
  group('withFallback', () {
    ClimateWindow w(int minutesAgo) => ClimateWindow(
      start: noon.subtract(Duration(minutes: minutesAgo)),
      avgC: 4,
      maxC: 4,
      minC: 4,
      humidity: 45,
    );

    test('uses the household windows when there are some', () async {
      final primary = Stream.value([w(30)]);
      var fallbackUsed = false;
      final out = await withFallback(primary, () {
        fallbackUsed = true;
        return Stream.value([w(60)]);
      }).first;
      expect(out.single.start, w(30).start);
      expect(fallbackUsed, isFalse);
    });

    test('falls back to the old path while the household is empty', () async {
      final out = await withFallback(
        Stream.value(<ClimateWindow>[]),
        () => Stream.value([w(60)]),
      ).first;
      expect(out.single.start, w(60).start);
    });

    test('falls back when the household path cannot be read', () async {
      final out = await withFallback(
        Stream<List<ClimateWindow>>.error('permission-denied'),
        () => Stream.value([w(60)]),
      ).first;
      expect(out.single.start, w(60).start);
    });

    test('household data takes over once it shows up', () async {
      final primary = StreamController<List<ClimateWindow>>();
      final fallback = StreamController<List<ClimateWindow>>();
      final seen = <int>[];
      final sub = withFallback(
        primary.stream,
        () => fallback.stream,
      ).listen((list) => seen.add(list.length));
      primary.add(<ClimateWindow>[]);
      await Future<void>.delayed(Duration.zero);
      fallback.add([w(60)]);
      await Future<void>.delayed(Duration.zero);
      primary.add([w(30), w(60)]);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [1, 2]);
      await sub.cancel();
      await primary.close();
      await fallback.close();
    });
  });
}
