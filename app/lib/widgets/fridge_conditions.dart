import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../screens/fridge_climate_screen.dart';
import '../services/climate_history.dart';
import '../theme/freshtrack.dart';
import '../utils/climate.dart';
import '../utils/food_keeper.dart';
import '../utils/inventory.dart';
import '../utils/sensor_battery.dart';

/// Loads the bundled USDA FoodKeeper table once per app run.
Future<FoodKeeper> loadFoodKeeper() => _foodKeeper ??= rootBundle
    .loadString('assets/foodkeeper_fridge.json')
    .then(FoodKeeper.fromJson)
    .catchError((Object _) => const FoodKeeper([]));
Future<FoodKeeper>? _foodKeeper;

/// Fridge temperature and humidity from the climate sensor, and which food
/// may have spoiled if the fridge ran warm.
///
/// Reads System 1's 30-minute averages from the household's
/// `climate/history`. Hidden until the sensor has reported at least once.
class FridgeConditionsCard extends StatefulWidget {
  const FridgeConditionsCard({
    super.key,
    required this.items,
    this.windows,
    this.battery,
    this.foodKeeper,
    this.now,
    this.onTap,
  });

  final List<InventoryItem> items;

  /// For tests; defaults to the last day or so of the household's
  /// `climate/history`.
  final Stream<List<ClimateWindow>>? windows;

  /// For tests; defaults to the household's `climate/battery`.
  final Stream<SensorBattery?>? battery;
  final FoodKeeper? foodKeeper;
  final DateTime? now;

  /// Called when the card is tapped. Defaults to opening the climate graphs.
  final VoidCallback? onTap;

  @override
  State<FridgeConditionsCard> createState() => _FridgeConditionsCardState();
}

class _FridgeConditionsCardState extends State<FridgeConditionsCard> {
  StreamSubscription<List<ClimateWindow>>? _sub;
  StreamSubscription<SensorBattery?>? _batterySub;
  List<ClimateWindow> _windows = const [];
  SensorBattery? _battery;
  FoodKeeper? _keeper;

  @override
  void initState() {
    super.initState();
    _keeper = widget.foodKeeper;
    if (_keeper == null) {
      loadFoodKeeper().then((k) {
        if (mounted) setState(() => _keeper = k);
      });
    }
    Stream<List<ClimateWindow>>? stream = widget.windows;
    if (stream == null) {
      try {
        // 30-minute windows: 60 of them is the last 30 hours.
        stream = climateHistory(60);
      } catch (_) {
        stream = null; // No Firebase (widget tests of other screens).
      }
    }
    _sub = stream?.listen(
      (w) => setState(() => _windows = w),
      onError: (Object _) {},
    );
    Stream<SensorBattery?>? battery = widget.battery;
    if (battery == null && widget.windows == null) {
      try {
        battery = sensorBattery();
      } catch (_) {
        battery = null; // No Firebase (widget tests of other screens).
      }
    }
    _batterySub = battery?.listen(
      (b) => setState(() => _battery = b),
      onError: (Object _) {},
    );
  }

  @override
  void dispose() {
    _batterySub?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  void _openGraphs() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FridgeClimateScreen(
          // A test stream can only be listened to once, so hand over what
          // the card already has.
          windows: widget.windows == null ? null : Stream.value(_windows),
          now: widget.now,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? DateTime.now();
    final c = assessFridge(_windows, now: now);
    final latest = c.latest;
    if (c.status == FridgeStatus.noData || latest == null) {
      return const SizedBox.shrink();
    }

    final temp = '${latest.avgF.round()}°F';
    final humidity = '${latest.humidity.round()}% humidity';
    final ago = now.difference(latest.start);
    final updated = formatAge(ago);

    final keeper = _keeper ?? const FoodKeeper([]);
    final atRisk = c.status == FridgeStatus.unsafe
        ? widget.items
              .where((i) => keeper.isPerishable(i.name, type: i.type))
              .toList()
        : const <InventoryItem>[];

    final (icon, color, background, title, body) = switch (c.status) {
      FridgeStatus.unsafe => (
        Icons.warning_amber_rounded,
        Ft.danger,
        Ft.dangerSoft,
        'Fridge was above 40°F for ${formatDuration(c.warmTime)}',
        atRisk.isEmpty
            ? 'In the last day. USDA says perishable food (meat, dairy, '
                  'eggs, leftovers) kept above 40°F for over 2 hours should '
                  'be thrown out.'
            : 'In the last day. USDA says perishable food kept above 40°F '
                  'for over 2 hours should be thrown out. Check these:',
      ),
      FridgeStatus.warm => (
        Icons.thermostat,
        Ft.warn,
        Ft.warnSoft,
        'Fridge is warm: $temp',
        'Food stays safe if it is back to 40°F or below within 2 hours '
            '(USDA). Check the door is shut.',
      ),
      FridgeStatus.stale => (
        Icons.sensors_off_outlined,
        Ft.muted,
        Ft.field,
        'Fridge sensor last reported $updated',
        'Last reading: $temp, $humidity. Check the sensor and the main '
            'terminal are on and connected.',
      ),
      _ => (
        Icons.ac_unit,
        Ft.green,
        Ft.greenSoft,
        'Fridge $temp · $humidity',
        'Average of the last 30 minutes, updated $updated.',
      ),
    };

    final shown = atRisk.take(5).toList();
    final battery = _battery;
    final showBattery = battery != null && !battery.isStale(now);
    return Semantics(
      container: true,
      button: true,
      label:
          '$title. $body ${shown.map((i) => i.name).join(', ')}'
          '${showBattery ? ' Sensor battery ${battery.percent} percent.' : ''}',
      hint: 'Shows temperature and humidity graphs',
      excludeSemantics: true,
      child: Material(
        key: const Key('fridge_conditions'),
        color: background,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap ?? _openGraphs,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 20, color: color),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          color: color,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 20, color: color),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  body,
                  style: const TextStyle(color: Ft.inkSoft, fontSize: 13),
                ),
                for (final item in shown)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '• ${item.name}',
                      key: ValueKey('at_risk_${item.key}'),
                      style: const TextStyle(
                        color: Ft.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (showBattery)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _BatteryLine(battery: battery),
                  ),
                if (atRisk.length > shown.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '+${atRisk.length - shown.length} more',
                      style: const TextStyle(color: Ft.muted, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Sensor battery 87%" with a small battery bar; red when low.
class _BatteryLine extends StatelessWidget {
  const _BatteryLine({required this.battery});

  final SensorBattery battery;

  @override
  Widget build(BuildContext context) {
    final color = battery.isLow ? Ft.danger : Ft.greenDark;
    final icon = battery.percent >= 90
        ? Icons.battery_full
        : battery.percent >= 50
        ? Icons.battery_5_bar
        : battery.percent > SensorBattery.lowPercent
        ? Icons.battery_3_bar
        : Icons.battery_alert;
    return Row(
      key: const Key('sensor_battery'),
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Text(
          battery.isLow
              ? 'Sensor battery ${battery.percent}% - charge it soon'
              : 'Sensor battery ${battery.percent}%',
          style: TextStyle(
            color: color,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
