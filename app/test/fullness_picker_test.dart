import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/widgets/fullness_picker.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    required ValueChanged<String> onChanged,
  }) async {
    // Phone width from the bug report.
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FullnessPicker(
              selected: kFullnessOptions.first,
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('all five full labels are shown at 375 px', (tester) async {
    await open(tester, onChanged: (_) {});

    // The row scrolls sideways, so bring each chip into view first.
    for (var i = 0; i < kFullnessOptions.length; i++) {
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('fullness_$i')),
        60,
        scrollable: find.descendant(
          of: find.byKey(const Key('fullness_picker')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text(kFullnessOptions[i]), findsOneWidget);
    }
  });

  testWidgets('each label sits inside its own chip at 375 px', (tester) async {
    await open(tester, onChanged: (_) {});

    for (var i = 0; i < kFullnessOptions.length; i++) {
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('fullness_$i')),
        60,
        scrollable: find.descendant(
          of: find.byKey(const Key('fullness_picker')),
          matching: find.byType(Scrollable),
        ),
      );
      final chip = tester.getRect(find.byKey(ValueKey('fullness_$i')));
      final text = tester.getRect(find.text(kFullnessOptions[i]));
      expect(chip.contains(text.topLeft), isTrue, reason: 'option $i');
      expect(chip.contains(text.bottomRight), isTrue, reason: 'option $i');
    }
  });

  testWidgets('tapping a chip calls onChanged with its label', (tester) async {
    final picked = <String>[];
    await open(tester, onChanged: picked.add);

    await tester.tap(find.text('🌓 1/2'));
    await tester.pump();

    expect(picked, ['🌓 1/2']);
  });
}
