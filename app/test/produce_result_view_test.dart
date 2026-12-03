import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/services/produce_reader.dart';
import 'package:smart_fridge/theme/freshtrack.dart';
import 'package:smart_fridge/widgets/produce_result_view.dart';

final today = DateTime(2026, 11, 19);

const banana = ProduceResult(
  name: 'Banana',
  category: 'fruit',
  condition: ProduceCondition.ripe,
  conditionNote: 'Yellow with a few brown spots.',
  confidence: 0.86,
  where: StorageSpot.counter,
  tips: [
    'Keep away from other fruit; it speeds ripening.',
    'Freeze peeled if they get too ripe.',
  ],
  counterDays: 3,
  fridgeDays: 7,
  freezerDays: 90,
  useWithinDays: 3,
  source: 'usda+vision',
);

double contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = l1 > l2 ? l1 : l2;
  final darker = l1 > l2 ? l2 : l1;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  late int adds;
  late int retakes;

  setUp(() {
    adds = 0;
    retakes = 0;
  });

  Future<void> show(
    WidgetTester tester,
    ProduceResult result, {
    Size size = const Size(430, 2400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: freshTrackTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ProduceResultView(
              result: result,
              today: today,
              onAdd: () => adds++,
              onRetake: () => retakes++,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows name, condition, days, storage, tips and buttons', (
    tester,
  ) async {
    await show(tester, banana);

    expect(find.text('Banana'), findsOneWidget);
    expect(find.text('Fruit'), findsOneWidget);
    expect(find.text('Ripe'), findsOneWidget);
    expect(find.text('Yellow with a few brown spots.'), findsOneWidget);
    expect(find.text('USE WITHIN'), findsOneWidget);
    expect(find.text('3 days'), findsWidgets);
    expect(find.textContaining('Sun, Nov 22'), findsWidgets);
    expect(
      find.text('Keep away from other fruit; it speeds ripening.'),
      findsOneWidget,
    );
    expect(find.text('Freeze peeled if they get too ripe.'), findsOneWidget);
    expect(find.byKey(const Key('produce_storage_counter')), findsOneWidget);
    expect(find.byKey(const Key('produce_storage_fridge')), findsOneWidget);
    expect(find.byKey(const Key('produce_storage_freezer')), findsOneWidget);
    expect(find.text('BEST'), findsOneWidget);
    expect(find.text('3 months'), findsOneWidget);
    expect(find.byKey(const Key('produce_source_usda')), findsOneWidget);
    expect(find.byKey(const Key('produce_disclaimer')), findsOneWidget);
    expect(find.byKey(const Key('produce_unsure')), findsNothing);
    expect(find.textContaining('safe to eat'), findsNothing);

    await tester.tap(find.byKey(const Key('produce_add')));
    await tester.tap(find.byKey(const Key('produce_retake')));
    expect(adds, 1);
    expect(retakes, 1);
  });

  testWidgets('the recommended place is highlighted', (tester) async {
    await show(tester, banana);
    BoxDecoration tile(String spot) =>
        tester
                .widget<Container>(find.byKey(Key('produce_storage_$spot')))
                .decoration!
            as BoxDecoration;
    expect(tile('counter').color, Ft.greenSoft);
    expect(tile('fridge').color, Ft.field);
  });

  testWidgets('condition pill is coloured by status', (tester) async {
    await show(
      tester,
      const ProduceResult(
        name: 'Tomato',
        condition: ProduceCondition.spoiling,
        conditionNote: 'Soft dark patch near the stem.',
        useWithinDays: 0,
      ),
    );
    final pill =
        tester
                .widget<Container>(find.byKey(const Key('produce_condition')))
                .decoration!
            as BoxDecoration;
    expect(pill.color, Ft.dangerSoft);
    expect(find.text('Signs of spoilage'), findsOneWidget);
    expect(find.textContaining('throw it out'), findsWidgets);
    expect(find.text('Use today'), findsOneWidget);
  });

  testWidgets('no estimate: no date, and the button says so', (tester) async {
    await show(tester, const ProduceResult(name: 'Kale'));
    expect(find.text('Check it by eye'), findsOneWidget);
    expect(find.textContaining('without a date'), findsOneWidget);
    expect(find.text('Hard to tell'), findsOneWidget);
    expect(find.byKey(const Key('produce_tips')), findsNothing);
    expect(find.byKey(const Key('produce_source_usda')), findsNothing);
    expect(find.byKey(const Key('produce_add')), findsOneWidget);
  });

  testWidgets('a low-confidence answer asks the user to check', (tester) async {
    await show(
      tester,
      const ProduceResult(name: 'Apple', confidence: 0.4, useWithinDays: 7),
    );
    expect(find.byKey(const Key('produce_unsure')), findsOneWidget);
    expect(find.textContaining('an apple'), findsOneWidget);
  });

  group('whole / cut and where it goes', () {
    const pineapple = ProduceResult(
      name: 'Pineapple',
      category: 'fruit',
      condition: ProduceCondition.ripe,
      where: StorageSpot.fridge,
      useWithinDays: 7,
      source: 'usda+vision',
      useWithin: {
        ProduceCut.whole: {
          StorageSpot.counter: 2,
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
      ripenFirst: true,
    );

    final picked = <Object>[];

    Future<void> showPicks(
      WidgetTester tester, {
      StorageSpot? spot,
      ProduceCut? cut,
      Size size = const Size(430, 2400),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: freshTrackTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ProduceResultView(
                result: pineapple,
                today: today,
                onAdd: () {},
                onRetake: () {},
                spot: spot,
                cut: cut,
                onSpotChanged: picked.add,
                onCutChanged: picked.add,
              ),
            ),
          ),
        ),
      );
    }

    setUp(picked.clear);

    testWidgets('starts on the server pick, whole, with USDA days', (
      tester,
    ) async {
      await showPicks(tester);
      expect(find.text('Where will you keep it?'), findsOneWidget);
      expect(find.byKey(const Key('produce_cut')), findsOneWidget);
      expect(find.text('7 days'), findsWidgets);
      expect(find.textContaining('Whole, in the fridge.'), findsOneWidget);
      expect(find.byKey(const Key('produce_source_usda')), findsOneWidget);
      expect(find.byKey(const Key('produce_source_estimate')), findsNothing);
    });

    testWidgets('tapping a place or Cut reports the pick', (tester) async {
      await showPicks(tester);
      await tester.tap(find.byKey(const Key('produce_pick_counter')));
      await tester.tap(find.text('Cut'));
      expect(picked, [StorageSpot.counter, ProduceCut.cut]);
    });

    testWidgets('cut in the fridge shows the shorter time', (tester) async {
      await showPicks(tester, cut: ProduceCut.cut);
      expect(find.text('3 days'), findsWidgets);
      expect(find.textContaining('Cut, in the fridge.'), findsOneWidget);
      expect(find.textContaining('Sun, Nov 22'), findsWidgets);
    });

    testWidgets('cut on the counter says to refrigerate it', (tester) async {
      await showPicks(tester, spot: StorageSpot.counter, cut: ProduceCut.cut);
      expect(find.text('Check it by eye'), findsOneWidget);
      expect(find.textContaining('more than 2 hours'), findsOneWidget);
    });

    testWidgets('a place USDA has no time for is marked as estimated', (
      tester,
    ) async {
      await showPicks(tester, spot: StorageSpot.counter);
      expect(find.text('2 days'), findsWidgets);
      expect(find.byKey(const Key('produce_source_estimate')), findsOneWidget);
      expect(find.byKey(const Key('produce_source_usda')), findsNothing);
    });

    testWidgets('fits a small phone', (tester) async {
      await showPicks(tester, size: const Size(320, 2400));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('fits a small phone without overflowing', (tester) async {
    await show(tester, banana, size: const Size(320, 2400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('adding shows a spinner and disables the button', (tester) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ProduceResultView(
              result: banana,
              today: today,
              saving: true,
              onAdd: () => adds++,
              onRetake: () => retakes++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('produce_add')));
    expect(adds, 0);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  group('ProduceErrorView', () {
    Future<void> showError(
      WidgetTester tester,
      ProduceError error, {
      VoidCallback? onTryAgain,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ProduceErrorView(
                error: error,
                onRetake: () => retakes++,
                onTryAgain: onTryAgain,
                onAddByHand: () {},
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('not produce: friendly copy and Retake, no retry', (
      tester,
    ) async {
      await showError(
        tester,
        const ProduceError(ProduceErrorKind.notProduce),
        onTryAgain: () {},
      );
      expect(find.text("That doesn't look like produce"), findsOneWidget);
      expect(find.byKey(const Key('produce_try_again')), findsNothing);
      await tester.tap(find.byKey(const Key('produce_error_retake')));
      expect(retakes, 1);
      expect(find.byKey(const Key('produce_add_by_hand')), findsOneWidget);
    });

    testWidgets('offline: offers to try the same photo again', (tester) async {
      var tries = 0;
      await showError(
        tester,
        const ProduceError(ProduceErrorKind.offline),
        onTryAgain: () => tries++,
      );
      expect(find.text("Couldn't reach the server"), findsOneWidget);
      await tester.tap(find.byKey(const Key('produce_try_again')));
      expect(tries, 1);
    });
  });

  test('condition colours are readable (WCAG AA)', () {
    for (final condition in ProduceCondition.values) {
      final c = conditionColors(condition);
      expect(
        contrast(c.fg, c.bg),
        greaterThanOrEqualTo(4.5),
        reason: condition.name,
      );
    }
  });

  test('keepsFor and shortDate', () {
    expect(keepsFor(1), '1 day');
    expect(keepsFor(5), '5 days');
    expect(keepsFor(14), '2 weeks');
    expect(keepsFor(90), '3 months');
    expect(shortDate(DateTime(2026, 11, 22)), 'Sun, Nov 22');
  });
}
