import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/add_item_screen.dart';
import 'package:smart_fridge/services/label_reader.dart';
import 'package:smart_fridge/services/product_lookup.dart';

final today = DateTime(2026, 9, 10);

void main() {
  late List<Map<String, Object?>> saved;

  setUp(() => saved = []);

  Future<void> open(
    WidgetTester tester, {
    String? scanned,
    ProductInfo? product,
    LabelReadResult? label,
  }) async {
    tester.view.physicalSize = const Size(430, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final screen = AddItemScreen(
      now: today,
      listenForDeviceScans: false,
      onSave: (item) async => saved.add(item),
      scanBarcode: (_) async => scanned,
      lookup: (_) async => product,
      readLabel: () async => label ?? const LabelReadResult(message: 'none'),
    );

    // Push the screen from a stand-in Inventory-Screen so Save can pop.
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () =>
                    Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => screen)),
                child: const Text('Inventory-Screen'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Inventory-Screen'));
    await tester.pumpAndSettle();
  }

  Future<void> pickTodayInPicker(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('add_item_date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('add_item_save')));
    await tester.pumpAndSettle();
  }

  testWidgets('opens on the Barcode tab with the mockup header', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Add to Fridge'), findsOneWidget);
    expect(find.text('QUICK INGEST'), findsOneWidget);
    expect(find.text('Tap to scan a barcode'), findsOneWidget);
  });

  testWidgets('README: empty name shows "Please enter an item name"', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('add_mode_produce')));
    await tester.pumpAndSettle();
    await tapSave(tester);
    expect(find.text('Please enter an item name'), findsOneWidget);
    expect(saved, isEmpty);
  });

  testWidgets(
    'README: Bread with no date shows "Please select an expiration date"',
    (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('add_mode_produce')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('add_item_name')), 'Bread');
      await tapSave(tester);
      expect(find.text('Please select an expiration date'), findsOneWidget);
      expect(saved, isEmpty);
    },
  );

  testWidgets('README: Save adds Apples and returns to the Inventory-Screen', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('add_mode_produce')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Apples'));
    await tester.pumpAndSettle();
    await pickTodayInPicker(tester);
    expect(find.text('09/10/2026'), findsOneWidget);

    await tapSave(tester);

    expect(saved.single['name'], 'Apples');
    expect(saved.single['type'], 'produce');
    expect(saved.single['expiration'], '2026-09-10');
    expect(saved.single['barcode'], '');
    expect(find.byType(AddItemScreen), findsNothing);
    expect(find.text('Inventory-Screen'), findsOneWidget);
    expect(find.text('Apples added to your fridge'), findsOneWidget);
  });

  testWidgets('scanning a known barcode fills in the product', (tester) async {
    await open(
      tester,
      scanned: '0123456789012',
      product: const ProductInfo(name: 'Whole Milk', brand: 'Horizon'),
    );
    await tester.tap(find.byKey(const Key('add_item_open_camera')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('add_item_product')), findsOneWidget);
    expect(find.text('UPC 0123456789012'), findsOneWidget);
    final name = tester.widget<TextField>(
      find.byKey(const Key('add_item_name')),
    );
    expect(name.controller!.text, 'Whole Milk');

    await pickTodayInPicker(tester);
    await tapSave(tester);
    expect(saved.single['barcode'], '0123456789012');
    expect(saved.single['type'], 'barcode');
  });

  testWidgets('product card shows size and reveals ingredients on tap', (
    tester,
  ) async {
    await open(
      tester,
      scanned: '016000275270',
      product: const ProductInfo(
        name: 'Cheerios',
        brand: 'General Mills',
        quantity: '12 oz',
        ingredients: 'whole grain oats, sugar, salt',
      ),
    );
    await tester.tap(find.byKey(const Key('add_item_open_camera')));
    await tester.pumpAndSettle();

    expect(find.text('General Mills · 12 oz'), findsOneWidget);
    expect(find.text('Product data from Open Food Facts'), findsOneWidget);
    expect(find.byKey(const Key('add_item_ingredients')), findsNothing);

    await tester.tap(find.byKey(const Key('add_item_ingredients_toggle')));
    await tester.pumpAndSettle();
    expect(find.text('whole grain oats, sugar, salt'), findsOneWidget);
  });

  testWidgets('README: unknown barcode asks for the item name', (tester) async {
    await open(tester, scanned: '999');
    await tester.tap(find.byKey(const Key('add_item_open_camera')));
    await tester.pumpAndSettle();
    expect(
      find.text('Barcode not recognized. Please enter the item name.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('add_item_name')), findsOneWidget);
  });

  testWidgets('Read from label fills in the date it found', (tester) async {
    await open(tester, label: LabelReadResult(date: DateTime(2026, 9, 20)));
    await tester.tap(find.byKey(const Key('add_item_read_label')));
    await tester.pumpAndSettle();
    expect(find.text('09/20/2026'), findsOneWidget);
  });

  testWidgets('Read from label explains when no date was found', (
    tester,
  ) async {
    await open(
      tester,
      label: const LabelReadResult(
        message: 'Expiration date not found. Please enter the date.',
      ),
    );
    await tester.tap(find.byKey(const Key('add_item_read_label')));
    await tester.pumpAndSettle();
    expect(
      find.text('Expiration date not found. Please enter the date.'),
      findsOneWidget,
    );
  });

  testWidgets('Manufacture-only label opens the picker', (tester) async {
    await open(
      tester,
      label: const LabelReadResult(
        message: kManufactureOnlyMessage,
        manufactureOnly: true,
      ),
    );
    await tester.tap(find.byKey(const Key('add_item_read_label')));
    await tester.pumpAndSettle();
    expect(find.text(kManufactureOnlyMessage), findsOneWidget);
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });

  testWidgets('Save & Add Another keeps the screen open and lists the item', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('add_mode_leftovers')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('add_item_name')), 'Pizza');
    await pickTodayInPicker(tester);
    await tester.tap(find.byKey(const Key('add_item_save_next')));
    await tester.pumpAndSettle();

    expect(saved.single['name'], 'Pizza');
    expect(find.byType(AddItemScreen), findsOneWidget);
    expect(find.text('ADDED THIS SESSION (1)'), findsOneWidget);
    // Leftovers start over with cooked today and the USDA use-by date.
    expect(find.text('09/14/2026'), findsOneWidget);
  });

  testWidgets('#16: an item can be saved without a date', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('add_mode_produce')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('add_item_name')), 'Soup');
    await tester.tap(find.byKey(const Key('add_item_save_no_date')));
    await tester.pumpAndSettle();

    expect(saved.single['name'], 'Soup');
    expect(saved.single['expiration'], '');
    expect(find.text('Soup added to your fridge'), findsOneWidget);
  });

  testWidgets('#16: saving without a date still needs a name', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('add_mode_produce')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add_item_save_no_date')));
    await tester.pumpAndSettle();

    expect(find.text('Please enter an item name'), findsOneWidget);
    expect(saved, isEmpty);
  });

  testWidgets('quick chips set the date from today', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('add_mode_leftovers')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('add_item_name')), 'Rice');
    await tester.tap(find.byKey(const Key('add_item_quick_7d')));
    await tester.pumpAndSettle();
    expect(find.text('09/17/2026'), findsOneWidget);

    await tapSave(tester);
    expect(saved.single['expiration'], '2026-09-17');
  });

  testWidgets('the "No date" chip saves the item without a date', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('add_mode_leftovers')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('add_item_name')), 'Soup');
    await tester.tap(find.byKey(const Key('add_item_quick_none')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add_item_save_no_date')), findsNothing);

    await tapSave(tester);
    expect(saved.single['expiration'], '');
    expect(find.text('Soup added to your fridge'), findsOneWidget);
  });

  testWidgets('tabs and the save bar fit a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: AddItemScreen(
          now: today,
          listenForDeviceScans: false,
          onSave: (item) async => saved.add(item),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Packaged'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('add_mode_produce'))).height,
      greaterThanOrEqualTo(48),
    );
    expect(
      tester.getSize(find.byKey(const Key('add_item_save'))).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('#16: the no-date button goes away once a date is picked', (
    tester,
  ) async {
    await open(tester);
    expect(find.byKey(const Key('add_item_save_no_date')), findsOneWidget);
    await pickTodayInPicker(tester);
    expect(find.byKey(const Key('add_item_save_no_date')), findsNothing);
  });
}
