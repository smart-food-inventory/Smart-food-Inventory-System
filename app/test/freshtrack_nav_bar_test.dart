import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/widgets/freshtrack_nav_bar.dart';

void main() {
  const items = [
    FtNavItem(icon: Icons.kitchen_outlined, label: 'Fridge'),
    FtNavItem(icon: Icons.shopping_cart_outlined, label: 'Shopping'),
    FtNavItem(icon: Icons.calendar_month_outlined, label: 'Calendar'),
  ];

  Future<({List<int> taps, List<String> scans})> pump(
    WidgetTester tester, {
    int current = 0,
  }) async {
    final taps = <int>[];
    final scans = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: FreshTrackNavBar(
            items: items,
            currentIndex: current,
            onTap: taps.add,
            onScanAdd: () => scans.add('scan'),
          ),
        ),
      ),
    );
    return (taps: taps, scans: scans);
  }

  testWidgets('shows every tab plus the Scan / Add button', (tester) async {
    await pump(tester);
    expect(find.text('Fridge'), findsOneWidget);
    expect(find.text('Shopping'), findsOneWidget);
    expect(find.text('Calendar'), findsOneWidget);
    expect(find.text('Scan / Add'), findsOneWidget);
  });

  testWidgets('puts Scan / Add after the first tab, like the mockup', (
    tester,
  ) async {
    await pump(tester);
    final fridgeX = tester.getCenter(find.text('Fridge')).dx;
    final scanX = tester.getCenter(find.text('Scan / Add')).dx;
    final shoppingX = tester.getCenter(find.text('Shopping')).dx;
    expect(fridgeX < scanX && scanX < shoppingX, isTrue);
  });

  testWidgets('tapping a tab reports its index', (tester) async {
    final result = await pump(tester);
    await tester.tap(find.byKey(const Key('nav_calendar')));
    await tester.tap(find.byKey(const Key('nav_shopping')));
    expect(result.taps, [2, 1]);
    expect(result.scans, isEmpty);
  });

  testWidgets('Scan / Add is an action, not a tab', (tester) async {
    final result = await pump(tester);
    await tester.tap(find.byKey(const Key('nav_scan_add')));
    expect(result.scans, ['scan']);
    expect(result.taps, isEmpty);
  });
}
