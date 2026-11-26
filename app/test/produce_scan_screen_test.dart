import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:smart_fridge/screens/add_item_screen.dart';
import 'package:smart_fridge/screens/produce_scan_screen.dart';
import 'package:smart_fridge/services/produce_reader.dart';
import 'package:smart_fridge/widgets/fullness_picker.dart';

/// A real 1x1 PNG, so the preview has something valid to decode.
final pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

const banana = ProduceResult(
  name: 'Banana',
  category: 'fruit',
  condition: ProduceCondition.ripe,
  conditionNote: 'Yellow with a few brown spots.',
  where: StorageSpot.counter,
  tips: ['Keep away from other fruit.'],
  counterDays: 3,
  fridgeDays: 7,
  freezerDays: 90,
  useWithinDays: 3,
  source: 'usda+vision',
);

// The plugins are never used here: the picker, the server and the database
// are all replaced with fakes.
void main() {
  late List<ImageSource> picks;
  late int reads;
  late List<Map<String, Object?>> saved;
  String? popped;

  setUp(() {
    picks = [];
    reads = 0;
    saved = [];
    popped = null;
  });

  Future<void> open(
    WidgetTester tester, {
    Future<ProduceResult> Function()? answer,
  }) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final screen = ProduceScanScreen(
      now: DateTime(2026, 11, 19),
      warmUp: false,
      cameraAvailable: true,
      pickPhoto: (source) async {
        picks.add(source);
        return Uint8List.fromList(pixel);
      },
      readProduce: (_) {
        reads++;
        return answer == null ? Future.value(banana) : answer();
      },
      onSave: (item) async => saved.add(item),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  popped = await Navigator.of(context)
                      .push<String>(MaterialPageRoute(builder: (_) => screen));
                },
                child: const Text('Add-Screen'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add-Screen'));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('photo, confirm, result, add: saves like the Add screen', (
    tester,
  ) async {
    await open(tester);
    expect(find.byKey(const Key('produce_take_photo')), findsOneWidget);
    expect(find.byKey(const Key('produce_pick_photo')), findsOneWidget);

    await tapKey(tester, 'produce_take_photo');
    expect(picks, [ImageSource.camera]);
    // Nothing goes to the server before the photo is confirmed.
    expect(reads, 0);
    expect(find.byKey(const Key('produce_confirm')), findsOneWidget);

    await tapKey(tester, 'produce_confirm');
    expect(reads, 1);
    expect(find.text('Banana'), findsOneWidget);
    expect(find.text('Ripe'), findsOneWidget);

    await tapKey(tester, 'produce_add');
    expect(saved, [
      {
        'name': 'Banana',
        'fullness': kFullnessOptions.first,
        'expiration': '2026-11-22',
        'type': 'produce',
        'barcode': '',
      },
    ]);
    expect(popped, 'Banana');
    expect(find.byType(ProduceScanScreen), findsNothing);
    expect(find.text('Banana added to your fridge'), findsOneWidget);
  });

  testWidgets('the fullness slider on the result is saved with the item', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'produce_take_photo');
    await tapKey(tester, 'produce_confirm');
    expect(find.byKey(const Key('produce_fullness')), findsOneWidget);

    await tester.ensureVisible(find.text('1/2'));
    await tester.tap(find.text('1/2'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'produce_add');

    expect(saved.single['fullness'], '🌓 1/2');
  });

  testWidgets('whole / cut and the place picked set the saved date', (
    tester,
  ) async {
    const pineapple = ProduceResult(
      name: 'Pineapple',
      category: 'fruit',
      condition: ProduceCondition.fresh,
      where: StorageSpot.fridge,
      useWithinDays: 7,
      source: 'usda+vision',
      useWithin: {
        ProduceCut.whole: {
          StorageSpot.counter: 3,
          StorageSpot.fridge: 7,
          StorageSpot.freezer: 360,
        },
        ProduceCut.cut: {
          StorageSpot.counter: null,
          StorageSpot.fridge: 3,
          StorageSpot.freezer: 360,
        },
      },
      usdaSpots: {StorageSpot.fridge, StorageSpot.freezer},
    );
    await open(tester, answer: () async => pineapple);
    await tapKey(tester, 'produce_take_photo');
    await tapKey(tester, 'produce_confirm');

    // Whole in the fridge is 7 days; cut drops it to 3.
    expect(find.text('7 days'), findsWidgets);
    await tester.ensureVisible(find.text('Cut'));
    await tester.tap(find.text('Cut'));
    await tester.pumpAndSettle();
    expect(find.text('3 days'), findsWidgets);

    await tapKey(tester, 'produce_add');
    expect(saved.single['expiration'], '2026-11-22');
  });

  testWidgets('picking the freezer saves the freezer date', (tester) async {
    const carrots = ProduceResult(
      name: 'Carrots',
      category: 'vegetable',
      condition: ProduceCondition.fresh,
      where: StorageSpot.fridge,
      source: 'usda+vision',
      useWithin: {
        ProduceCut.whole: {
          StorageSpot.counter: null,
          StorageSpot.fridge: 21,
          StorageSpot.freezer: 360,
        },
      },
      usdaSpots: {StorageSpot.fridge, StorageSpot.freezer},
    );
    await open(tester, answer: () async => carrots);
    await tapKey(tester, 'produce_take_photo');
    await tapKey(tester, 'produce_confirm');
    await tapKey(tester, 'produce_pick_freezer');
    await tapKey(tester, 'produce_add');
    expect(saved.single['expiration'], '2027-11-14');
  });

  testWidgets('not produce: friendly message, Retake opens the camera', (
    tester,
  ) async {
    await open(
      tester,
      answer: () async => throw const ProduceError(
        ProduceErrorKind.notProduce,
        'This looks like a coffee mug.',
      ),
    );
    await tapKey(tester, 'produce_take_photo');
    await tapKey(tester, 'produce_confirm');

    expect(find.text("That doesn't look like produce"), findsOneWidget);
    expect(find.text('This looks like a coffee mug.'), findsOneWidget);
    expect(find.byKey(const Key('produce_try_again')), findsNothing);

    await tapKey(tester, 'produce_error_retake');
    expect(picks, [ImageSource.camera, ImageSource.camera]);
    expect(find.byKey(const Key('produce_confirm')), findsOneWidget);
    expect(reads, 1);
  });

  testWidgets('offline: Try again sends the same photo once more', (
    tester,
  ) async {
    await open(
      tester,
      answer: () async => throw const ProduceError(ProduceErrorKind.offline),
    );
    await tapKey(tester, 'produce_pick_photo');
    expect(picks, [ImageSource.gallery]);
    await tapKey(tester, 'produce_confirm');
    expect(find.text("Couldn't reach the server"), findsOneWidget);

    await tapKey(tester, 'produce_try_again');
    expect(reads, 2);
    expect(saved, isEmpty);
  });

  testWidgets('the Produce tab has a Scan produce entry', (tester) async {
    tester.view.physicalSize = const Size(430, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: AddItemScreen(
          listenForDeviceScans: false,
          onSave: (_) async {},
          scanProduce: (_) async => 'Banana',
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('add_mode_produce')));
    await tester.pumpAndSettle();

    expect(find.text('Scan produce'), findsOneWidget);
    await tester.tap(find.byKey(const Key('add_item_scan_produce')));
    await tester.pumpAndSettle();

    expect(find.text('ADDED THIS SESSION (1)'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Banana'), findsOneWidget);
  });
}
