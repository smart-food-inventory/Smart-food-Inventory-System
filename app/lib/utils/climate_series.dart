/// Turns the `bme/history` averages into something a graph can draw:
/// the points for a range, gaps, min / avg / max and tick values.
///
/// Pure Dart, so it is unit tested directly (see climate_series_test.dart).
library;

import 'dart:math' as math;

import 'climate.dart';

/// How much history a graph shows.
enum ClimateRange {
  day('24 hours', Duration(hours: 24)),
  week('7 days', Duration(days: 7));

  const ClimateRange(this.label, this.span);

  final String label;
  final Duration span;
}

/// More than this between two points breaks the line (sensor or System 1
/// was off), instead of drawing a line through data that was never there.
const kClimateGap = Duration(hours: 1);

/// One point on a graph.
class SeriesPoint {
  const SeriesPoint(this.time, this.value);

  final DateTime time;
  final double value;
}

/// Temperature in °F, one point per window.
List<SeriesPoint> temperatureSeries(List<ClimateWindow> windows) => [
  for (final w in windows) SeriesPoint(w.start, w.avgF),
];

/// Relative humidity in %, one point per window.
List<SeriesPoint> humiditySeries(List<ClimateWindow> windows) => [
  for (final w in windows) SeriesPoint(w.start, w.humidity),
];

/// The points inside the last [range] before [now], oldest first.
List<SeriesPoint> pointsInRange(
  List<SeriesPoint> points,
  ClimateRange range,
  DateTime now,
) {
  final from = now.subtract(range.span);
  final out = [
    for (final p in points)
      if (!p.time.isBefore(from) && !p.time.isAfter(now)) p,
  ];
  out.sort((a, b) => a.time.compareTo(b.time));
  return out;
}

/// Keeps a long list drawable: when there are more than [maxPoints], points
/// are averaged into equal time buckets. Shorter lists are returned as is.
List<SeriesPoint> downsample(List<SeriesPoint> points, int maxPoints) {
  if (maxPoints < 2 || points.length <= maxPoints) return points;
  final first = points.first.time.millisecondsSinceEpoch;
  final last = points.last.time.millisecondsSinceEpoch;
  final width = math.max(1, (last - first) / maxPoints);

  final sums = <int, double>{};
  final times = <int, double>{};
  final counts = <int, int>{};
  for (final p in points) {
    final ms = p.time.millisecondsSinceEpoch;
    final b = math.min(maxPoints - 1, ((ms - first) / width).floor());
    sums[b] = (sums[b] ?? 0) + p.value;
    times[b] = (times[b] ?? 0) + ms;
    counts[b] = (counts[b] ?? 0) + 1;
  }
  final buckets = counts.keys.toList()..sort();
  return [
    for (final b in buckets)
      SeriesPoint(
        DateTime.fromMillisecondsSinceEpoch((times[b]! / counts[b]!).round()),
        sums[b]! / counts[b]!,
      ),
  ];
}

/// Splits [points] (oldest first) into runs with no gap longer than [maxGap].
List<List<SeriesPoint>> splitAtGaps(
  List<SeriesPoint> points, {
  Duration maxGap = kClimateGap,
}) {
  final out = <List<SeriesPoint>>[];
  for (final p in points) {
    if (out.isEmpty || p.time.difference(out.last.last.time) > maxGap) {
      out.add([p]);
    } else {
      out.last.add(p);
    }
  }
  return out;
}

/// Lowest, average and highest value of a series.
class SeriesStats {
  const SeriesStats({required this.min, required this.avg, required this.max});

  final double min;
  final double avg;
  final double max;
}

/// Null when there are no points.
SeriesStats? statsOf(List<SeriesPoint> points) {
  if (points.isEmpty) return null;
  var lo = points.first.value;
  var hi = lo;
  var sum = 0.0;
  for (final p in points) {
    lo = math.min(lo, p.value);
    hi = math.max(hi, p.value);
    sum += p.value;
  }
  return SeriesStats(min: lo, avg: sum / points.length, max: hi);
}

/// A y axis with round tick values that covers the data.
class NiceScale {
  const NiceScale({required this.min, required this.max, required this.step});

  final double min;
  final double max;
  final double step;

  /// From [min] to [max] in steps of [step].
  List<double> get ticks {
    final count = ((max - min) / step).round();
    return [for (var i = 0; i <= count; i++) _clean(min + i * step)];
  }
}

// Gets rid of 0.30000000000000004 style noise.
double _clean(double v) => double.parse(v.toStringAsFixed(6));

/// Rounds a step up to 1, 2, 2.5, 5 or 10 times a power of ten.
double _niceStep(double raw) {
  final exp = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final f = raw / exp;
  final nice = f <= 1
      ? 1
      : f <= 2
      ? 2
      : f <= 2.5
      ? 2.5
      : f <= 5
      ? 5
      : 10;
  return nice * exp;
}

/// Round axis values around [lo]..[hi], about [target] ticks.
///
/// A flat series (lo == hi) still gets a usable axis. With [floorAtZero] the
/// axis never goes below 0, and with [capAt] never above it (humidity).
NiceScale niceScale(
  double lo,
  double hi, {
  int target = 5,
  bool floorAtZero = false,
  double? capAt,
}) {
  var a = math.min(lo, hi);
  var b = math.max(lo, hi);
  if (b - a < 1e-9) {
    a -= 1;
    b += 1;
  }
  final step = _niceStep((b - a) / math.max(1, target - 1));
  var min = (a / step).floorToDouble() * step;
  var max = (b / step).ceilToDouble() * step;
  if (floorAtZero && min < 0) min = 0;
  if (capAt != null && max > capAt) {
    max = (capAt / step).floorToDouble() * step;
    if (max < b) max = capAt;
  }
  return NiceScale(min: _clean(min), max: _clean(max), step: _clean(step));
}

/// A label on the time axis.
class TimeTick {
  const TimeTick(this.time, this.label);

  final DateTime time;
  final String label;
}

/// "12 AM", "6 AM", "12 PM", "6 PM".
String hourLabel(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h ${t.hour < 12 ? 'AM' : 'PM'}';
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Mon" .. "Sun".
String weekdayLabel(DateTime t) => _weekdays[t.weekday - 1];

/// "3:30 PM".
String clockLabel(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// Labels for the time axis between [from] and [to] (local time): every
/// 6 hours for a day, every midnight for a week.
List<TimeTick> timeTicks(ClimateRange range, DateTime from, DateTime to) {
  final out = <TimeTick>[];
  if (range == ClimateRange.day) {
    var t = DateTime(from.year, from.month, from.day, from.hour);
    while (t.hour % 6 != 0 || t.isBefore(from)) {
      t = DateTime(t.year, t.month, t.day, t.hour + 1);
    }
    for (; !t.isAfter(to); t = DateTime(t.year, t.month, t.day, t.hour + 6)) {
      out.add(TimeTick(t, hourLabel(t)));
    }
  } else {
    var t = DateTime(from.year, from.month, from.day);
    if (t.isBefore(from)) t = DateTime(t.year, t.month, t.day + 1);
    for (; !t.isAfter(to); t = DateTime(t.year, t.month, t.day + 1)) {
      out.add(TimeTick(t, weekdayLabel(t)));
    }
  }
  return out;
}

/// Tooltip time: "3:30 PM" for a day, "Tue 3:30 PM" for a week.
String tooltipTime(ClimateRange range, DateTime t) => range == ClimateRange.day
    ? clockLabel(t)
    : '${weekdayLabel(t)} ${clockLabel(t)}';
