import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/utils/climate.dart';
import 'package:smart_fridge/utils/food_keeper.dart';
import 'package:smart_fridge/screens/fridge_climate_screen.dart';
import 'package:smart_fridge/utils/inventory.dart';
import 'package:smart_fridge/utils/sensor_battery.dart';
import 'package:smart_fridge/widgets/fridge_conditions.dart';

final noon = DateTime(2026, 11, 12, 12);

ClimateWindow at(int minutesAgo, double c) => ClimateWindow(
  start: noon.subtract(Duration(minutes: minutesAgo)),
  avgC: c,
  maxC: c,
  minC: c,
  humidity: 44,
);

const keeper = FoodKeeper([
  FoodKeeperEntry(
    name: 'Yogurt',
    category: 'Dairy Products & Eggs',
    minDays: 7,
    maxDays: 14,
  ),
  FoodKeeperEntry(
    name: 'Apples',
    category: 'Produce / Fresh Fruits',
    minDays: 28,
    maxDays: 42,
  ),
]);

const items = [
  InventoryItem(key: 'a', name: 'Greek Yogurt', expiration: ''),
  InventoryItem(key: 'b', name: 'Apples', expiration: ''),
  InventoryItem(key: 'c', name: 'Pizza', expiration: '', type: 'leftovers'),
];

Future<void> pump(
  WidgetTester tester,
  List<ClimateWindow> w, {
  VoidCallback? onTap,
  SensorBattery? battery,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: FridgeConditionsCard(
          items: items,
          windows: Stream.value(w),
          battery: battery == null ? null : Stream.value(battery),
          foodKeeper: keeper,
          now: noon,
          onTap: onTap,
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('hidden until the sensor reports', (tester) async {
    await pump(tester, []);
    expect(find.byKey(const Key('fridge_conditions')), findsNothing);
  });

  testWidgets('cold fridge: temperature and humidity', (tester) async {
    await pump(tester, [at(40, 3), at(10, 3.3)]);
    expect(find.text('Fridge 38°F · 44% humidity'), findsOneWidget);
    expect(find.textContaining('updated 10 min ago'), findsOneWidget);
  });

  testWidgets('warm fridge: says what to do', (tester) async {
    await pump(tester, [at(40, 3), at(10, 7)]);
    expect(find.text('Fridge is warm: 45°F'), findsOneWidget);
    expect(find.byKey(const ValueKey('at_risk_a')), findsNothing);
  });

  testWidgets('over 2 hours warm: lists the perishable food', (tester) async {
    await pump(tester, [for (var m = 150; m >= 0; m -= 30) at(m, 7)]);
    expect(find.textContaining('above 40°F for 2 h'), findsOneWidget);
    expect(find.byKey(const ValueKey('at_risk_a')), findsOneWidget); // yogurt
    expect(
      find.byKey(const ValueKey('at_risk_c')),
      findsOneWidget,
    ); // leftovers
    expect(find.byKey(const ValueKey('at_risk_b')), findsNothing); // apples
  });

  testWidgets('sensor offline', (tester) async {
    await pump(tester, [at(200, 3)]);
    expect(find.textContaining('last reported 3 h 20 min ago'), findsOneWidget);
  });

  testWidgets('long ages are in days, not hours', (tester) async {
    await pump(tester, [at(37 * 24 * 60, 3)]);
    expect(find.textContaining('last reported 37 days ago'), findsOneWidget);
    expect(find.textContaining(' h '), findsNothing);
  });

  testWidgets('tapping the card calls onTap', (tester) async {
    var taps = 0;
    await pump(tester, [at(10, 3)], onTap: () => taps++);
    await tester.tap(find.byKey(const Key('fridge_conditions')));
    expect(taps, 1);
  });

  testWidgets('tapping the card opens the climate graphs', (tester) async {
    await pump(tester, [at(40, 3), at(10, 3.3)]);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    await tester.tap(find.byKey(const Key('fridge_conditions')));
    await tester.pumpAndSettle();
    expect(find.byType(FridgeClimateScreen), findsOneWidget);
    expect(find.byKey(const Key('temp_stats')), findsOneWidget);
  });

  testWidgets('shows the sensor battery when it has reported', (tester) async {
    await pump(
      tester,
      [at(10, 3)],
      battery: SensorBattery(
        volts: 3.95,
        percent: 72,
        at: noon.subtract(const Duration(minutes: 5)),
      ),
    );
    expect(find.text('Sensor battery 72%'), findsOneWidget);
  });

  testWidgets('low battery asks to charge it', (tester) async {
    await pump(
      tester,
      [at(10, 3)],
      battery: SensorBattery(
        volts: 3.5,
        percent: 10,
        at: noon.subtract(const Duration(minutes: 5)),
      ),
    );
    expect(find.text('Sensor battery 10% - charge it soon'), findsOneWidget);
  });

  testWidgets('no battery line when it has not reported', (tester) async {
    await pump(tester, [at(10, 3)]);
    expect(find.byKey(const Key('sensor_battery')), findsNothing);
  });
}
