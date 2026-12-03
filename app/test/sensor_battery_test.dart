import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/sensor_battery.dart';

void main() {
  test('reads v, pct and ts', () {
    final b = SensorBattery.fromValue({'v': 3.92, 'pct': 68, 'ts': 1796280000});
    expect(b, isNotNull);
    expect(b!.volts, 3.92);
    expect(b.percent, 68);
    expect(b.isLow, isFalse);
    expect(b.at, DateTime.fromMillisecondsSinceEpoch(1796280000 * 1000));
  });

  test('low at 20% or less', () {
    expect(
      SensorBattery.fromValue({'v': 3.6, 'pct': 20, 'ts': 1})!.isLow,
      isTrue,
    );
  });

  test('clamps the percentage', () {
    expect(
      SensorBattery.fromValue({'v': 4.3, 'pct': 140, 'ts': 1})!.percent,
      100,
    );
  });

  test('missing or bad data is null', () {
    expect(SensorBattery.fromValue(null), isNull);
    expect(SensorBattery.fromValue({'v': 3.9}), isNull);
    expect(SensorBattery.fromValue({'v': 'x', 'pct': 5, 'ts': 1}), isNull);
  });

  test('stale after an hour', () {
    final b = SensorBattery.fromValue({'v': 3.9, 'pct': 65, 'ts': 1000})!;
    expect(b.isStale(b.at.add(const Duration(minutes: 59))), isFalse);
    expect(b.isStale(b.at.add(const Duration(minutes: 61))), isTrue);
  });
}
