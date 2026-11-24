import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/widgets/fullness_picker.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    String selected = '🌕 Full',
    required ValueChanged<String> onChanged,
  }) async {
    // Narrowest phone we support.
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FullnessPicker(selected: selected, onChanged: onChanged),
          ),
        ),
      ),
    );
  }

  group('stops', () {
    test('empty is 0 and full is 4', () {
      expect(fullnessStop('🌑 Empty'), 0);
      expect(fullnessStop('🌒 1/4'), 1);
      expect(fullnessStop('🌓 1/2'), 2);
      expect(fullnessStop('🌔 3/4'), 3);
      expect(fullnessStop('🌕 Full'), 4);
    });

    test('an unknown value counts as full', () {
      expect(fullnessStop(''), 4);
      expect(fullnessStop('lots'), 4);
    });

    test('a stop maps back to the stored value', () {
      for (final v in kFullnessOptions) {
        expect(fullnessAtStop(fullnessStop(v)), v);
      }
    });
  });

  testWidgets('shows a slider at the selected stop', (tester) async {
    await open(tester, selected: '🌓 1/2', onChanged: (_) {});

    final slider = tester.widget<Slider>(
      find.byKey(const Key('fullness_picker')),
    );
    expect(slider.value, 2);
    expect(slider.divisions, 4);
  });

  testWidgets('all five labels fit at 375 px', (tester) async {
    await open(tester, onChanged: (_) {});

    for (final label in ['Empty', '1/4', '1/2', '3/4', 'Full']) {
      expect(find.text(label), findsOneWidget);
    }
    final width = tester.view.physicalSize.width;
    for (var i = 0; i < 5; i++) {
      final r = tester.getRect(find.byKey(ValueKey('fullness_$i')));
      expect(r.left >= 0 && r.right <= width, isTrue, reason: 'label $i');
    }
  });

  testWidgets('dragging to the left end picks Empty', (tester) async {
    final picked = <String>[];
    await open(tester, onChanged: picked.add);

    await tester.drag(
      find.byKey(const Key('fullness_picker')),
      const Offset(-600, 0),
    );
    await tester.pump();

    expect(picked.last, '🌑 Empty');
  });

  testWidgets('tapping a label picks that stop', (tester) async {
    final picked = <String>[];
    await open(tester, onChanged: picked.add);

    await tester.tap(find.text('1/2'));
    await tester.pump();

    expect(picked, ['🌓 1/2']);
  });

  testWidgets('tapping the current stop does nothing', (tester) async {
    final picked = <String>[];
    await open(tester, onChanged: picked.add);

    await tester.tap(find.text('Full'));
    await tester.pump();

    expect(picked, isEmpty);
  });
}
