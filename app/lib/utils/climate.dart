/// Fridge conditions from the climate sensor (System 2 -> System 1).
///
/// System 1 averages the sensor's readings and uploads one record per
/// window (30 minutes by default) to
/// `users/<householdId>/climate/history/<window start, seconds>` (older
/// firmware wrote the same records to the shared `bme/history`):
/// `{ts, t, tx, tn, h, hx, p, g, n}` = start time, average / max / min
/// temperature in °C, average / max humidity in %, pressure, gas resistance
/// and how many readings were averaged.
///
/// The safety rule is USDA's: a fridge should be at 40 °F (4.4 °C) or
/// below, and perishable food held above 40 °F for more than 2 hours should
/// be thrown out. Pure Dart, so it is unit tested directly.
library;

import 'dart:async';

/// 40 °F, the USDA limit for a safe fridge.
const kFridgeSafeMaxC = 4.4;

/// Time above [kFridgeSafeMaxC] after which perishables are unsafe (USDA).
const kUnsafeWarmTime = Duration(hours: 2);

/// How far back warm time is counted.
const kWarmLookback = Duration(hours: 24);

/// The window System 1 averages over. Older one-minute records are shorter;
/// each record counts for the time until the next one, up to this.
const kClimateWindow = Duration(minutes: 30);

/// No new average for this long means the sensor or System 1 is offline.
const kClimateStaleAfter = Duration(hours: 2);

double celsiusToF(double c) => c * 9 / 5 + 32;

/// One averaged window.
class ClimateWindow {
  const ClimateWindow({
    required this.start,
    required this.avgC,
    required this.maxC,
    required this.minC,
    required this.humidity,
    this.readings = 0,
  });

  final DateTime start;
  final double avgC;
  final double maxC;
  final double minC;

  /// Average relative humidity, %.
  final double humidity;
  final int readings;

  double get avgF => celsiusToF(avgC);

  /// Reads one `bme/history` record; null when it is not usable.
  static ClimateWindow? fromMap(Object? key, Object? value) {
    if (value is! Map) return null;
    double? n(Object? v) => v is num ? v.toDouble() : null;
    final ts = n(value['ts']) ?? double.tryParse('$key');
    final t = n(value['t']);
    final h = n(value['h']);
    if (ts == null || t == null || h == null) return null;
    // Sensor glitches (e.g. -1000 placeholders) are not fridge readings.
    if (t < -40 || t > 85 || h < 0 || h > 100) return null;
    return ClimateWindow(
      start: DateTime.fromMillisecondsSinceEpoch(
        (ts * 1000).round(),
        isUtc: true,
      ).toLocal(),
      avgC: t,
      maxC: n(value['tx']) ?? t,
      minC: n(value['tn']) ?? t,
      humidity: h,
      readings: n(value['n'])?.toInt() ?? 0,
    );
  }
}

/// All usable windows in a `bme/history` snapshot, oldest first.
List<ClimateWindow> windowsFromSnapshot(Object? value) {
  final out = <ClimateWindow>[];
  if (value is Map) {
    value.forEach((k, v) {
      final w = ClimateWindow.fromMap(k, v);
      if (w != null) out.add(w);
    });
  } else if (value is List) {
    for (var i = 0; i < value.length; i++) {
      final w = ClimateWindow.fromMap(i, value[i]);
      if (w != null) out.add(w);
    }
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

/// Windows from [primary], or from [fallback()] while [primary] has none.
///
/// Used so the app reads the household's own climate history and only falls
/// back to the old shared `bme/history` until the fridge is reflashed. The
/// fallback is only listened to while [primary] is empty (or has failed), and
/// is dropped as soon as [primary] has data.
Stream<List<ClimateWindow>> withFallback(
  Stream<List<ClimateWindow>> primary,
  Stream<List<ClimateWindow>> Function() fallback,
) {
  late final StreamController<List<ClimateWindow>> controller;
  StreamSubscription<List<ClimateWindow>>? primarySub;
  StreamSubscription<List<ClimateWindow>>? fallbackSub;
  var primaryHasData = false;

  void startFallback() {
    if (fallbackSub != null || controller.isClosed) return;
    fallbackSub = fallback().listen(
      (w) {
        if (!primaryHasData) controller.add(w);
      },
      onError: (Object e) {
        if (!primaryHasData) controller.addError(e);
      },
    );
  }

  controller = StreamController<List<ClimateWindow>>(
    onListen: () {
      primarySub = primary.listen(
        (w) {
          if (w.isNotEmpty) {
            primaryHasData = true;
            fallbackSub?.cancel();
            fallbackSub = null;
            controller.add(w);
          } else {
            primaryHasData = false;
            startFallback();
          }
        },
        onError: (Object _) {
          if (!primaryHasData) startFallback();
        },
      );
    },
    onCancel: () async {
      await primarySub?.cancel();
      await fallbackSub?.cancel();
    },
  );
  return controller.stream;
}

enum FridgeStatus {
  /// No sensor data at all.
  noData,

  /// The last average is old: the sensor or System 1 is offline.
  stale,

  /// At or below 40 °F.
  ok,

  /// Above 40 °F now, but not yet for 2 hours.
  warm,

  /// Above 40 °F for 2 hours or more in the last day.
  unsafe,
}

class FridgeConditions {
  const FridgeConditions({
    required this.status,
    this.latest,
    this.warmTime = Duration.zero,
  });

  final FridgeStatus status;
  final ClimateWindow? latest;

  /// Total time above 40 °F in the last [kWarmLookback].
  final Duration warmTime;
}

/// Works out the fridge's state from its averages.
///
/// Warm time is counted cumulatively over the last day, which is stricter
/// than one unbroken stretch: bacteria keep growing each time the fridge
/// warms up.
FridgeConditions assessFridge(List<ClimateWindow> windows, {DateTime? now}) {
  if (windows.isEmpty) {
    return const FridgeConditions(status: FridgeStatus.noData);
  }
  final at = now ?? DateTime.now();
  final latest = windows.last;
  final since = at.subtract(kWarmLookback);

  var warm = Duration.zero;
  for (var i = 0; i < windows.length; i++) {
    final w = windows[i];
    final next = i + 1 < windows.length
        ? windows[i + 1].start
        : w.start.add(kClimateWindow);
    var end = next.isBefore(w.start.add(kClimateWindow))
        ? next
        : w.start.add(kClimateWindow);
    if (end.isAfter(at)) end = at;
    final start = w.start.isBefore(since) ? since : w.start;
    if (!end.isAfter(start) || w.avgC <= kFridgeSafeMaxC) continue;
    warm += end.difference(start);
  }

  final FridgeStatus status;
  if (warm >= kUnsafeWarmTime) {
    status = FridgeStatus.unsafe;
  } else if (at.difference(latest.start) > kClimateStaleAfter) {
    status = FridgeStatus.stale;
  } else if (latest.avgC > kFridgeSafeMaxC) {
    status = FridgeStatus.warm;
  } else {
    status = FridgeStatus.ok;
  }
  return FridgeConditions(status: status, latest: latest, warmTime: warm);
}

/// "2 h 30 min", "45 min".
String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  if (h == 0) return '$m min';
  if (m == 0) return '$h h';
  return '$h h $m min';
}

/// How long ago something was: "just now", "45 min ago", "3 h 20 min ago",
/// and from two days on "37 days ago" (not "885 h").
String formatAge(Duration age) {
  if (age.inMinutes < 1) return 'just now';
  if (age.inHours < 48) return '${formatDuration(age)} ago';
  return '${age.inDays} days ago';
}
