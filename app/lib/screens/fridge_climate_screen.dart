import 'dart:async';
import 'dart:math' as math;

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';
import '../utils/climate.dart';
import '../utils/climate_series.dart';
import '../widgets/climate_chart.dart';

/// 40 °F in the same °F the graph is drawn in.
final double kFridgeSafeMaxF = celsiusToF(kFridgeSafeMaxC);

/// Fridge temperature and humidity over the last 24 hours or 7 days, from
/// System 1's 30-minute averages in `bme/history`.
class FridgeClimateScreen extends StatefulWidget {
  const FridgeClimateScreen({super.key, this.windows, this.now});

  /// For tests; defaults to the last week of `bme/history`.
  final Stream<List<ClimateWindow>>? windows;
  final DateTime? now;

  @override
  State<FridgeClimateScreen> createState() => _FridgeClimateScreenState();
}

class _FridgeClimateScreenState extends State<FridgeClimateScreen> {
  StreamSubscription<List<ClimateWindow>>? _sub;
  List<ClimateWindow> _windows = const [];
  ClimateRange _range = ClimateRange.day;
  bool _loaded = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    Stream<List<ClimateWindow>>? stream = widget.windows;
    if (stream == null) {
      try {
        // 30-minute windows: 7 days is 336, plus a little spare.
        stream = FirebaseDatabase.instance
            .ref('bme/history')
            .orderByKey()
            .limitToLast(350)
            .onValue
            .map((e) => windowsFromSnapshot(e.snapshot.value));
      } catch (_) {
        stream = null; // No Firebase (widget tests).
      }
    }
    if (stream == null) {
      _loaded = true;
      return;
    }
    _sub = stream.listen(
      (w) => setState(() {
        _windows = w;
        _loaded = true;
        _failed = false;
      }),
      onError: (Object _) => setState(() {
        _loaded = true;
        _failed = true;
      }),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Fridge climate')),
      body: SafeArea(child: _body(context)),
    );
  }

  Widget _body(BuildContext context) {
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_failed && _windows.isEmpty) {
      return const _EmptyState(
        icon: Icons.cloud_off_outlined,
        message: 'Could not load readings. Check your connection.',
      );
    }
    if (_windows.isEmpty) return const _EmptyState();

    final now = widget.now ?? DateTime.now();
    final from = now.subtract(_range.span);
    final ticks = timeTicks(_range, from, now);

    final temps = downsample(
      pointsInRange(temperatureSeries(_windows), _range, now),
      400,
    );
    final humidity = downsample(
      pointsInRange(humiditySeries(_windows), _range, now),
      400,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(conditions: assessFridge(_windows, now: now), now: now),
          const SizedBox(height: 14),
          _RangeToggle(
            range: _range,
            onChanged: (r) => setState(() => _range = r),
          ),
          const SizedBox(height: 14),
          if (temps.isEmpty)
            const _EmptyState(inline: true)
          else ...[
            _temperatureCard(temps, from, now, ticks),
            const SizedBox(height: 14),
            _humidityCard(humidity, from, now, ticks),
          ],
        ],
      ),
    );
  }

  Widget _temperatureCard(
    List<SeriesPoint> points,
    DateTime from,
    DateTime now,
    List<TimeTick> ticks,
  ) {
    final stats = statsOf(points)!;
    // Always show the 40°F line, even when the fridge is much colder.
    final scale = niceScale(
      math.min(stats.min, kFridgeSafeMaxF),
      math.max(stats.max, kFridgeSafeMaxF),
    );
    String f(double v) => '${v.toStringAsFixed(1)}°F';
    return _ChartCard(
      key: const Key('temperature_card'),
      title: 'Temperature',
      chart: ClimateChart(
        segments: splitAtGaps(points),
        from: from,
        to: now,
        scale: scale,
        xTicks: ticks,
        range: _range,
        format: f,
        color: Ft.green,
        threshold: kFridgeSafeMaxF,
        thresholdLabel: '40°F',
        safeBand: true,
        semanticLabel:
            'Temperature graph, ${_range.label}. Lowest ${f(stats.min)}, '
            'average ${f(stats.avg)}, highest ${f(stats.max)}.',
      ),
      stats: _Stats(
        key: const Key('temp_stats'),
        min: f(stats.min),
        avg: f(stats.avg),
        max: f(stats.max),
      ),
      footer: const _Legend(),
    );
  }

  Widget _humidityCard(
    List<SeriesPoint> points,
    DateTime from,
    DateTime now,
    List<TimeTick> ticks,
  ) {
    final stats = statsOf(points)!;
    final scale = niceScale(
      stats.min,
      stats.max,
      floorAtZero: true,
      capAt: 100,
    );
    String f(double v) => '${v.round()}%';
    return _ChartCard(
      key: const Key('humidity_card'),
      title: 'Humidity',
      chart: ClimateChart(
        segments: splitAtGaps(points),
        from: from,
        to: now,
        scale: scale,
        xTicks: ticks,
        range: _range,
        format: f,
        color: Ft.forest,
        semanticLabel:
            'Humidity graph, ${_range.label}. Lowest ${f(stats.min)}, '
            'average ${f(stats.avg)}, highest ${f(stats.max)}.',
      ),
      stats: _Stats(
        key: const Key('humidity_stats'),
        min: f(stats.min),
        avg: f(stats.avg),
        max: f(stats.max),
      ),
    );
  }
}

BoxDecoration _cardDecoration() => BoxDecoration(
  color: Ft.card,
  borderRadius: BorderRadius.circular(Ft.radius),
  border: Border.all(color: Ft.borderSoft),
  boxShadow: Ft.cardShadow,
);

class _Header extends StatelessWidget {
  const _Header({required this.conditions, required this.now});

  final FridgeConditions conditions;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final latest = conditions.latest;
    if (latest == null) return const SizedBox.shrink();

    final (icon, color, background, label) = switch (conditions.status) {
      FridgeStatus.unsafe => (
        Icons.warning_amber_rounded,
        Ft.danger,
        Ft.dangerSoft,
        'Unsafe',
      ),
      FridgeStatus.warm => (
        Icons.thermostat,
        Ft.warn,
        Ft.warnSoft,
        'Warm',
      ),
      FridgeStatus.stale => (
        Icons.sensors_off_outlined,
        Ft.muted,
        Ft.field,
        'Sensor offline',
      ),
      _ => (Icons.check_circle_outline, Ft.greenDark, Ft.greenSoft, 'OK'),
    };

    final detail = switch (conditions.status) {
      FridgeStatus.unsafe =>
        'Above 40°F for ${formatDuration(conditions.warmTime)} in the last '
            'day. Perishable food may need to be thrown out.',
      FridgeStatus.warm =>
        'Above 40°F now. Food stays safe if it is back to 40°F or below '
            'within 2 hours.',
      FridgeStatus.stale =>
        'No new readings. Check System 2 is powered and System 1 is online.',
      _ => 'At or below 40°F, the USDA limit for a safe fridge.',
    };

    return Container(
      key: const Key('climate_header'),
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                key: const Key('climate_status'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 15, color: color),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Flexible(
                child: Text(
                  'Updated ${formatAge(now.difference(latest.start))}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Ft.muted, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _Reading(
                  label: 'TEMPERATURE',
                  value: '${latest.avgF.round()}°F',
                  valueKey: const Key('climate_temp'),
                ),
              ),
              Expanded(
                child: _Reading(
                  label: 'HUMIDITY',
                  value: '${latest.humidity.round()}%',
                  valueKey: const Key('climate_humidity'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(detail, style: const TextStyle(color: Ft.inkSoft, fontSize: 13)),
        ],
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading({
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Ft.eyebrow.copyWith(color: Ft.muted)),
        const SizedBox(height: 2),
        Text(
          value,
          key: valueKey,
          style: const TextStyle(
            color: Ft.ink,
            fontSize: 32,
            height: 1.15,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
          ),
        ),
      ],
    );
  }
}

class _RangeToggle extends StatelessWidget {
  const _RangeToggle({required this.range, required this.onChanged});

  final ClimateRange range;
  final ValueChanged<ClimateRange> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Ft.field,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
      ),
      child: Row(
        children: [
          for (final r in ClimateRange.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: r == range,
                label: r.label,
                excludeSemantics: true,
                child: GestureDetector(
                  key: Key('range_${r.name}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(r),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: r == range ? Ft.card : Colors.transparent,
                      borderRadius: BorderRadius.circular(Ft.radiusSmall - 3),
                      boxShadow: r == range ? Ft.cardShadow : null,
                    ),
                    child: Text(
                      r.label,
                      style: TextStyle(
                        color: r == range ? Ft.ink : Ft.muted,
                        fontSize: 13.5,
                        fontWeight: r == range
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    super.key,
    required this.title,
    required this.chart,
    required this.stats,
    this.footer,
  });

  final String title;
  final Widget chart;
  final Widget stats;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Ft.sectionTitle),
          const SizedBox(height: 10),
          chart,
          const SizedBox(height: 10),
          stats,
          if (footer != null) ...[const SizedBox(height: 12), footer!],
        ],
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({
    super.key,
    required this.min,
    required this.avg,
    required this.max,
  });

  final String min;
  final String avg;
  final String max;

  @override
  Widget build(BuildContext context) {
    Widget cell(String label, String value) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: Ft.field,
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Ft.label),
            const SizedBox(height: 2),
            Text(
              value,
              style: const TextStyle(
                color: Ft.ink,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );

    return Row(
      children: [
        cell('Min', min),
        const SizedBox(width: 8),
        cell('Avg', avg),
        const SizedBox(width: 8),
        cell('Max', max),
      ],
    );
  }
}

/// Explains the shaded area and the warning colour under the temperature graph.
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    Widget item(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(color: Ft.muted, fontSize: 12)),
      ],
    );

    return Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        item(Ft.green.withValues(alpha: 0.25), '40°F or below (USDA limit)'),
        item(Ft.warn, 'Above 40°F'),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    this.icon = Icons.sensors_off_outlined,
    this.message =
        'No readings yet — make sure System 2 is powered and System 1 is '
        'online',
    this.inline = false,
  });

  final IconData icon;
  final String message;

  /// Inside the scrolling page (no readings in this range only).
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: Ft.mutedLight),
          const SizedBox(height: 12),
          Text(
            message,
            key: const Key('climate_empty'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Ft.inkSoft, fontSize: 14),
          ),
        ],
      ),
    );
    return inline ? content : Center(child: content);
  }
}
