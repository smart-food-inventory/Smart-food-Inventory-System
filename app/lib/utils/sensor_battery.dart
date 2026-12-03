/// System 2's battery, saved by the fridge screen to
/// `users/<householdId>/climate/battery` as `{v, pct, ts}`.
class SensorBattery {
  const SensorBattery({
    required this.volts,
    required this.percent,
    required this.at,
  });

  /// Null when the value is missing or not readable.
  static SensorBattery? fromValue(Object? value) {
    if (value is! Map) return null;
    final v = value['v'], pct = value['pct'], ts = value['ts'];
    if (v is! num || pct is! num || ts is! num) return null;
    return SensorBattery(
      volts: v.toDouble(),
      percent: pct.round().clamp(0, 100),
      at: DateTime.fromMillisecondsSinceEpoch(ts.toInt() * 1000),
    );
  }

  final double volts;
  final int percent;
  final DateTime at;

  /// At or under this the app shows it in red.
  static const lowPercent = 20;

  bool get isLow => percent <= lowPercent;

  /// Older than an hour: the sensor or fridge screen stopped reporting.
  bool isStale(DateTime now) => now.difference(at) > const Duration(hours: 1);
}
