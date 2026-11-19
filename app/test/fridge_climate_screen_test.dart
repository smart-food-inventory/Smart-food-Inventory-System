import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/fridge_climate_screen.dart';
import 'package:smart_fridge/utils/climate.dart';

final noon = DateTime(2026, 11, 12, 12);

ClimateWindow at(int minutesAgo, double c, {double humidity = 44}) =>
    ClimateWindow(
      start: noon.subtract(Duration(minutes: minutesAgo)),
      avgC: c,
      maxC: c,
      minC: c,
      humidity: humidity,
    );

/// Four cold windows today and one warmer, more humid one three days ago.
List<ClimateWindow> week() => [
  at(3 * 24 * 60, 6, humidity: 60),
  at(120, 3),
  at(90, 3),
  at(60, 3),
  at(30, 3),
];

Future<void> pump(
  WidgetTester tester,
  List<ClimateWindow> windows, {
  DateTime? now,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: FridgeClimateScreen(
        windows: Stream.value(windows),
        now: now ?? noon,
      ),
    ),
  );
  await tester.pump();
}

Finder inKey(String key, String text) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

void main() {
  testWidgets('header: current temperature, humidity and status', (
    tester,
  ) async {
    await pump(tester, week());
    expect(find.text('Fridge climate'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('climate_temp'))).data,
      '37°F',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('climate_humidity'))).data,
      '44%',
    );
    expect(inKey('climate_status', 'OK'), findsOneWidget);
    expect(find.text('Updated 30 min ago'), findsOneWidget);
  });

  testWidgets('24 hours: min, avg and max under each graph', (tester) async {
    await pump(tester, week());
    expect(find.byType(CustomPaint), findsWidgets);
    expect(inKey('temp_stats', 'Min'), findsOneWidget);
    expect(inKey('temp_stats', 'Avg'), findsOneWidget);
    expect(inKey('temp_stats', 'Max'), findsOneWidget);
    // 3 °C is 37.4 °F, and the warmer window from 3 days ago is left out.
    expect(inKey('temp_stats', '37.4°F'), findsNWidgets(3));
    expect(inKey('humidity_stats', '44%'), findsNWidgets(3));
  });

  testWidgets('7 days: the toggle brings in the older readings', (
    tester,
  ) async {
    await pump(tester, week());
    await tester.tap(find.byKey(const Key('range_week')));
    await tester.pump();
    expect(inKey('temp_stats', '37.4°F'), findsOneWidget); // min
    expect(inKey('temp_stats', '38.5°F'), findsOneWidget); // avg
    expect(inKey('temp_stats', '42.8°F'), findsOneWidget); // max
    expect(inKey('humidity_stats', '44%'), findsOneWidget); // min
    expect(inKey('humidity_stats', '47%'), findsOneWidget); // avg
    expect(inKey('humidity_stats', '60%'), findsOneWidget); // max

    await tester.tap(find.byKey(const Key('range_day')));
    await tester.pump();
    expect(inKey('temp_stats', '37.4°F'), findsNWidgets(3));
  });

  testWidgets('both range names are on the toggle', (tester) async {
    await pump(tester, week());
    expect(find.text('24 hours'), findsOneWidget);
    expect(find.text('7 days'), findsOneWidget);
  });

  testWidgets('warm fridge shows the warm status', (tester) async {
    await pump(tester, [at(60, 3), at(30, 7)]);
    expect(inKey('climate_status', 'Warm'), findsOneWidget);
    expect(find.text('45°F'), findsOneWidget);
  });

  testWidgets('sensor offline is called out', (tester) async {
    await pump(tester, [at(240, 3), at(200, 3)]);
    expect(inKey('climate_status', 'Sensor offline'), findsOneWidget);
  });

  testWidgets('touching the graph does not break it', (tester) async {
    await pump(tester, week());
    final chart = find.byKey(const Key('climate_chart_paint')).first;
    await tester.tap(chart);
    await tester.pump();
    await tester.drag(chart, const Offset(-80, 0));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('no readings: says what to check', (tester) async {
    await pump(tester, []);
    expect(
      find.text(
        'No readings yet — make sure System 2 is powered and System 1 is '
        'online',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('temp_stats')), findsNothing);
  });

  testWidgets('only old readings: empty state under the header', (
    tester,
  ) async {
    await pump(tester, [at(3 * 24 * 60, 3)]);
    expect(find.byKey(const Key('climate_empty')), findsOneWidget);
    expect(find.byKey(const Key('temp_stats')), findsNothing);
    await tester.tap(find.byKey(const Key('range_week')));
    await tester.pump();
    expect(find.byKey(const Key('temp_stats')), findsOneWidget);
  });
}
