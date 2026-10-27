import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/fridge_screen.dart';
import 'package:smart_fridge/theme/freshtrack.dart';
import 'package:smart_fridge/utils/inventory.dart';

final today = DateTime(2026, 9, 10);

const milk = InventoryItem(
  key: 'm',
  name: 'Milk',
  expiration: '2026-09-20',
  type: 'barcode',
);
const soup = InventoryItem(key: 's', name: 'Soup', expiration: '');

/// WCAG contrast ratio between two colours.
double contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = l1 > l2 ? l1 : l2;
  final darker = l1 > l2 ? l2 : l1;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  Future<void> pump(
    WidgetTester tester,
    List<InventoryItem> items, {
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = const Size(430, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: FridgeView(
            items: items,
            now: today,
            showSignOut: false,
            onEaten: (_) {},
            onDelete: (_) {},
            onUpdate: (_, _) {},
            onAddItem: () {},
          ),
        ),
      ),
    );
  }

  group('contrast (WCAG AA, 4.5:1 for small text)', () {
    final pairs = <String, (Color, Color)>{
      'ink on white': (Ft.ink, Colors.white),
      'soft ink on white': (Ft.inkSoft, Colors.white),
      'muted on white': (Ft.muted, Colors.white),
      'muted on page background': (Ft.muted, Ft.scaffold),
      'muted on input field': (Ft.muted, Ft.field),
      'warning on its tint': (Ft.warn, Ft.warnSoft),
      'error on its tint': (Ft.danger, Ft.dangerSoft),
      'error on white': (Ft.danger, Colors.white),
      'dark green on its tint': (Ft.greenDark, Ft.greenSoft),
      'white on dark green': (Colors.white, Ft.greenDark),
    };

    pairs.forEach((name, colors) {
      test(name, () {
        expect(contrast(colors.$1, colors.$2), greaterThanOrEqualTo(4.5));
      });
    });
  });

  group('screen reader labels', () {
    testWidgets('the Eaten button says which item it is for', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, [milk]);
      expect(find.bySemanticsLabel('Mark Milk as eaten'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the Needs date badge is announced as a button', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester, [soup]);
      expect(
        find.bySemanticsLabel('Needs date. Tap to add an expiration date.'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('stat cards read as "label: value"', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, [milk]);
      expect(find.bySemanticsLabel('TOTAL ITEMS: 1'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the item menu has a tooltip naming the item', (tester) async {
      await pump(tester, [milk]);
      expect(find.byTooltip('More options for Milk'), findsOneWidget);
    });
  });

  group('tap targets', () {
    testWidgets('Eaten and Add date are at least 48 px tall', (tester) async {
      await pump(tester, [milk, soup]);
      expect(
        tester.getSize(find.byKey(const Key('eaten_m'))).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        tester.getSize(find.byKey(const Key('needs_date_s'))).height,
        greaterThanOrEqualTo(48),
      );
    });
  });

  group('large system fonts', () {
    for (final scale in [1.3, 1.6]) {
      testWidgets('inventory lays out at ${scale}x text without overflow', (
        tester,
      ) async {
        await pump(tester, [milk, soup], textScale: scale);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
