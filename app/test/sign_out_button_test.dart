import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/widgets/sign_out_button.dart';

void main() {
  Future<void> pumpButton(WidgetTester tester) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: const [SignOutButton()]),
        ),
      ),
    );
  }

  testWidgets('shows a sign out button', (tester) async {
    await pumpButton(tester);
    expect(find.byKey(const Key('sign_out_button')), findsOneWidget);
    expect(find.byIcon(Icons.logout), findsOneWidget);
  });

  testWidgets('asks before signing out', (tester) async {
    await pumpButton(tester);
    await tester.tap(find.byKey(const Key('sign_out_button')));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
  });

  testWidgets('cancel closes the dialog and stays signed in', (tester) async {
    await pumpButton(tester);
    await tester.tap(find.byKey(const Key('sign_out_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign_out_cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsNothing);
  });
}
