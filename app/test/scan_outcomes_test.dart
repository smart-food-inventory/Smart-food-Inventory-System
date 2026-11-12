import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/add_item_screen.dart';
import 'package:smart_fridge/services/label_reader.dart';
import 'package:smart_fridge/services/product_lookup.dart';
import 'package:smart_fridge/utils/item_validation.dart';

/// Decision table DT-1 (docs/03): what happens to a scan, by what was
/// recovered. C1 barcode decoded, C2 product resolved, C3 date recovered.
///
/// | Rule | C1 | C2 | C3 | Saved as                                  |
/// |------|----|----|----|-------------------------------------------|
/// | R1   | Y  | Y  | Y  | product name, date, barcode               |
/// | R2   | Y  | Y  | N  | product name, "Needs date", barcode       |
/// | R3   | Y  | N  | Y  | typed name, date, barcode kept (A4)       |
/// | R4   | Y  | N  | N  | typed name, "Needs date", barcode kept    |
/// | R5   | N  | -  | Y  | typed name, date, no barcode              |
/// | R6   | N  | -  | N  | typed name, "Needs date", no barcode      |
///
/// The device side (A7/A8 LED indications) is covered on hardware.
final today = DateTime(2026, 9, 10);
final labelDate = DateTime(2026, 9, 20);
const code = '0123456789012';

Future<List<Map<String, Object?>>> runScan(
  WidgetTester tester, {
  required bool decoded,
  required bool resolved,
  required bool dated,
  String typedName = 'Mystery jar',
}) async {
  tester.view.physicalSize = const Size(430, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final saved = <Map<String, Object?>>[];
  final lookups = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: AddItemScreen(
        now: today,
        listenForDeviceScans: false,
        onSave: (item) async => saved.add(item),
        scanBarcode: (_) async => decoded ? code : null,
        lookup: (barcode) async {
          lookups.add(barcode);
          return resolved ? const ProductInfo(name: 'Whole Milk') : null;
        },
        readLabel: () async => dated
            ? LabelReadResult(date: labelDate)
            : const LabelReadResult(
                message: 'Expiration date not found. Please enter the date.',
              ),
      ),
    ),
  );

  await tester.tap(find.byKey(const Key('add_item_open_camera')));
  await tester.pumpAndSettle();

  // No barcode means nothing to look up (C2 cannot vary).
  expect(lookups, decoded ? [code] : isEmpty);

  // A5: when nothing names the product, the screen asks for a name.
  if (!decoded) {
    expect(find.byKey(const Key('add_item_scan_missed')), findsOneWidget);
    expect(find.text(kNoBarcodeScanned), findsOneWidget);
  } else if (!resolved) {
    expect(find.byKey(const Key('add_item_barcode_unknown')), findsOneWidget);
  }
  if (!(decoded && resolved)) {
    await tester.enterText(find.byKey(const Key('add_item_name')), typedName);
    await tester.pump();
  }

  await tester.tap(find.byKey(const Key('add_item_read_label')));
  await tester.pumpAndSettle();

  // A6: no date means it is saved without one ("Needs date").
  await tester.tap(
    find.byKey(Key(dated ? 'add_item_save' : 'add_item_save_no_date')),
  );
  await tester.pumpAndSettle();
  return saved;
}

void main() {
  group('DT-1 scan outcomes', () {
    testWidgets('R1: barcode, product and date', (tester) async {
      final saved = await runScan(
        tester,
        decoded: true,
        resolved: true,
        dated: true,
      );
      expect(saved.single['name'], 'Whole Milk');
      expect(saved.single['expiration'], '2026-09-20');
      expect(saved.single['barcode'], code);
    });

    testWidgets('R2: barcode and product, no date', (tester) async {
      final saved = await runScan(
        tester,
        decoded: true,
        resolved: true,
        dated: false,
      );
      expect(saved.single['name'], 'Whole Milk');
      expect(saved.single['expiration'], '');
      expect(saved.single['barcode'], code);
    });

    testWidgets('R3: unknown barcode with a date keeps the barcode', (
      tester,
    ) async {
      final saved = await runScan(
        tester,
        decoded: true,
        resolved: false,
        dated: true,
      );
      expect(saved.single['name'], 'Mystery jar');
      expect(saved.single['expiration'], '2026-09-20');
      expect(saved.single['barcode'], code);
    });

    testWidgets('R4: unknown barcode, no date', (tester) async {
      final saved = await runScan(
        tester,
        decoded: true,
        resolved: false,
        dated: false,
      );
      expect(saved.single['name'], 'Mystery jar');
      expect(saved.single['expiration'], '');
      expect(saved.single['barcode'], code);
    });

    testWidgets('R5: no barcode, date read from the label', (tester) async {
      final saved = await runScan(
        tester,
        decoded: false,
        resolved: false,
        dated: true,
      );
      expect(saved.single['name'], 'Mystery jar');
      expect(saved.single['expiration'], '2026-09-20');
      expect(saved.single['barcode'], '');
    });

    testWidgets('R6: no barcode and no date', (tester) async {
      final saved = await runScan(
        tester,
        decoded: false,
        resolved: false,
        dated: false,
      );
      expect(saved.single['name'], 'Mystery jar');
      expect(saved.single['expiration'], '');
      expect(saved.single['barcode'], '');
    });
  });

  testWidgets('typing a barcode after a missed scan clears the notice', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: AddItemScreen(
          now: today,
          listenForDeviceScans: false,
          onSave: (_) async {},
          scanBarcode: (_) async => null,
          lookup: (_) async => const ProductInfo(name: 'Whole Milk'),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('add_item_open_camera')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add_item_scan_missed')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('add_item_barcode')), code);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add_item_scan_missed')), findsNothing);
    expect(find.text('Whole Milk'), findsWidgets);
  });

  testWidgets('before any scan, barcode mode shows no name box', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AddItemScreen(
          now: today,
          listenForDeviceScans: false,
          onSave: (_) async {},
        ),
      ),
    );
    expect(find.byKey(const Key('add_item_name')), findsNothing);
    expect(find.byKey(const Key('add_item_scan_missed')), findsNothing);
  });
}
