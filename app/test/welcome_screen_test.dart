import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/login_screen.dart';
import 'package:smart_fridge/screens/welcome_screen.dart';

void main() {
  Future<void> pump(WidgetTester tester, {Size size = const Size(430, 900)}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(const MaterialApp(home: WelcomeScreen()));
  }

  testWidgets('shows the name, the pitch and the three features', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('FreshTrack'), findsOneWidget);
    expect(find.text('Scan barcodes'), findsOneWidget);
    expect(find.text('Read expiration dates'), findsOneWidget);
    expect(find.text('Fridge climate'), findsOneWidget);
  });

  for (final key in ['welcome_get_started', 'welcome_sign_in']) {
    testWidgets('$key opens the Login-Screen', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byKey(const Key('login_email_field')), findsOneWidget);
      expect(find.byKey(const Key('login_password_field')), findsOneWidget);
    });
  }

  testWidgets('buttons are at least 48 px tall', (tester) async {
    await pump(tester);
    for (final key in ['welcome_get_started', 'welcome_sign_in']) {
      expect(
        tester.getSize(find.byKey(Key(key))).height,
        greaterThanOrEqualTo(48),
      );
    }
  });

  testWidgets('fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: const WelcomeScreen(),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
