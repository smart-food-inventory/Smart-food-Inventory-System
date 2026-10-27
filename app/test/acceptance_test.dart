import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/add_item_screen.dart';
import 'package:smart_fridge/screens/fridge_screen.dart';
import 'package:smart_fridge/services/label_reader.dart';
import 'package:smart_fridge/services/product_lookup.dart';
import 'package:smart_fridge/utils/auth_validation.dart';
import 'package:smart_fridge/utils/inventory.dart';

/// One test per README acceptance criterion that is not already covered in a
/// screen's own test file, plus the scan-to-inventory flow (#21).
final today = DateTime(2026, 9, 10);

void main() {
  group('Login messages', () {
    test('an empty box asks for both email and password', () {
      const message = 'Please enter both email and password';
      expect(validateLoginForm('', 'pw'), message);
      expect(validateLoginForm('a@b.com', ''), message);
      expect(validateLoginForm('   ', 'pw'), message);
    });

    test('a filled form is allowed through', () {
      expect(validateLoginForm('a@b.com', 'pw'), isNull);
    });

    test('a wrong password says "Incorrect email or password"', () {
      expect(
        messageForAuthCode('wrong-password'),
        'Incorrect email or password',
      );
      expect(
        messageForAuthCode('user-not-found'),
        'Incorrect email or password',
      );
    });
  });

  testWidgets('scan a barcode, read the date, see it in the inventory', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final saved = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: AddItemScreen(
          now: today,
          listenForDeviceScans: false,
          onSave: (item) async => saved.add(item),
          scanBarcode: (_) async => '0123456789012',
          lookup: (_) async =>
              const ProductInfo(name: 'Whole Milk', brand: 'Horizon'),
          readLabel: () async => LabelReadResult(date: DateTime(2026, 9, 20)),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('add_item_open_camera')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add_item_read_label')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add_item_save')));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));

    // Show the row the way the database would hand it back.
    final item = InventoryItem.fromMap('k1', saved.single);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FridgeView(
            items: [item],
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

    expect(find.text('Whole Milk'), findsOneWidget);
    expect(find.textContaining('Expires in 10 days'), findsOneWidget);
  });

  testWidgets('a scan with no readable date lands as "Needs date"', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final saved = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: AddItemScreen(
          now: today,
          listenForDeviceScans: false,
          onSave: (item) async => saved.add(item),
          scanBarcode: (_) async => '0123456789012',
          lookup: (_) async =>
              const ProductInfo(name: 'Yogurt', brand: 'Dannon'),
          readLabel: () async => const LabelReadResult(
            message: 'Expiration date not found. Please enter the date.',
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('add_item_open_camera')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add_item_read_label')));
    await tester.pumpAndSettle();
    expect(
      find.text('Expiration date not found. Please enter the date.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('add_item_save_no_date')));
    await tester.pumpAndSettle();

    final item = InventoryItem.fromMap('k2', saved.single);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FridgeView(
            items: [item],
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

    expect(find.text('Yogurt'), findsOneWidget);
    expect(find.textContaining('Needs date'), findsOneWidget);
  });
}
