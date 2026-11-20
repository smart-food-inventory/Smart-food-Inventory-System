import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:smart_fridge/screens/add_item_screen.dart';
import 'package:smart_fridge/utils/item_photo.dart';

/// A real 1x1 PNG, so the thumbnail has something valid to decode.
final pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

final today = DateTime(2026, 9, 10);

// The picker and the database are replaced with fakes.
void main() {
  late List<Map<String, Object?>> saved;
  late List<ImageSource> picks;
  Uint8List? nextPhoto;

  setUp(() {
    saved = [];
    picks = [];
    nextPhoto = Uint8List.fromList(pixel);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: AddItemScreen(
          now: today,
          listenForDeviceScans: false,
          onSave: (item) async => saved.add(item),
          pickPhoto: (source) async {
            picks.add(source);
            return nextPhoto;
          },
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('add_mode_leftovers')));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('shows the photo card, name, cooked date and USDA use-by', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Add a photo'), findsOneWidget);
    expect(find.byKey(const Key('add_item_photo_camera')), findsOneWidget);
    expect(find.byKey(const Key('add_item_photo_library')), findsOneWidget);
    expect(find.byKey(const Key('add_item_name')), findsOneWidget);
    expect(find.text('Cooked on'), findsOneWidget);
    // Cooked today, use by 4 days later.
    expect(find.text('09/10/2026'), findsOneWidget);
    expect(find.text('09/14/2026'), findsOneWidget);
    expect(find.text('USDA: 3–4 days in the fridge'), findsOneWidget);
  });

  testWidgets('a picked photo shows as a thumbnail and is saved', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'add_item_photo_library');
    expect(picks, [ImageSource.gallery]);
    expect(find.byKey(const Key('add_item_photo_thumb')), findsOneWidget);
    expect(find.text('Add a photo'), findsNothing);

    await tester.enterText(find.byKey(const Key('add_item_name')), 'Pizza');
    await tapKey(tester, 'add_item_save');

    final item = saved.single;
    expect(item['name'], 'Pizza');
    expect(item['type'], 'leftovers');
    expect(item['expiration'], '2026-09-14');
    expect(item['cooked'], '2026-09-10');
    expect(item['image'], photoDataUri(Uint8List.fromList(pixel)));
  });

  testWidgets('the camera button asks the picker for the camera', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'add_item_photo_camera');
    expect(picks, [ImageSource.camera]);
  });

  testWidgets('Remove puts the buttons back and nothing is saved', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'add_item_photo_library');
    await tapKey(tester, 'add_item_photo_remove');
    expect(find.byKey(const Key('add_item_photo_thumb')), findsNothing);
    expect(find.text('Add a photo'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('add_item_name')), 'Rice');
    await tapKey(tester, 'add_item_save');
    expect(saved.single.containsKey('image'), isFalse);
  });

  testWidgets('backing out of the picker changes nothing', (tester) async {
    await open(tester);
    nextPhoto = null;
    await tapKey(tester, 'add_item_photo_library');
    expect(find.byKey(const Key('add_item_photo_thumb')), findsNothing);
    expect(find.byKey(const Key('add_item_error')), findsNothing);
  });

  testWidgets('a photo over 40 KB is refused', (tester) async {
    await open(tester);
    final big = Uint8List(kItemPhotoMaxBytes + 1)
      ..[0] = 0xFF
      ..[1] = 0xD8
      ..[2] = 0xFF;
    nextPhoto = big;
    await tapKey(tester, 'add_item_photo_library');
    expect(find.byKey(const Key('add_item_photo_thumb')), findsNothing);
    expect(find.byKey(const Key('add_item_error')), findsOneWidget);
  });

  testWidgets('an earlier cooked date moves the use-by date with it', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'add_item_cooked');
    await tester.tap(find.text('8'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('09/08/2026'), findsOneWidget);
    expect(find.text('09/12/2026'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('add_item_name')), 'Pasta');
    await tapKey(tester, 'add_item_save');
    expect(saved.single['cooked'], '2026-09-08');
    expect(saved.single['expiration'], '2026-09-12');
  });

  testWidgets('a use-by date the user chose is kept', (tester) async {
    await open(tester);
    await tapKey(tester, 'add_item_quick_7d');
    expect(find.text('09/17/2026'), findsOneWidget);

    await tapKey(tester, 'add_item_cooked');
    await tester.tap(find.text('8'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('09/17/2026'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('add_item_name')), 'Stew');
    await tapKey(tester, 'add_item_save');
    expect(saved.single['expiration'], '2026-09-17');
  });

  testWidgets('leaving the tab drops the photo and the default date', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'add_item_photo_library');
    await tapKey(tester, 'add_mode_produce');
    expect(find.text('Select a date'), findsOneWidget);
    expect(find.text('USDA: 3–4 days in the fridge'), findsNothing);

    await tapKey(tester, 'add_mode_leftovers');
    expect(find.byKey(const Key('add_item_photo_thumb')), findsNothing);
    expect(find.text('09/14/2026'), findsOneWidget);
  });
}
