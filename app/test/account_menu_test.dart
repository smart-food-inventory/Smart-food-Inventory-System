import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/widgets/account_menu.dart';

void main() {
  Future<void> pumpMenu(WidgetTester tester, {Size? size}) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: AccountMenuButton())),
      ),
    );
  }

  testWidgets(
    'tapping the avatar shows Household, Link fridge screen and Sign out',
    (tester) async {
      await pumpMenu(tester);

      await tester.tap(find.byKey(const Key('account_menu_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('account_menu_household')), findsOneWidget);
      expect(find.byKey(const Key('account_menu_reminders')), findsOneWidget);
      expect(find.byKey(const Key('account_menu_link_fridge')), findsOneWidget);
      expect(find.byKey(const Key('account_menu_sign_out')), findsOneWidget);
    },
  );

  testWidgets('the avatar and every menu row are at least 48 px tall', (
    tester,
  ) async {
    await pumpMenu(tester);
    final avatar = tester.getSize(find.byKey(const Key('account_menu_button')));
    expect(avatar.width, greaterThanOrEqualTo(48));
    expect(avatar.height, greaterThanOrEqualTo(48));

    await tester.tap(find.byKey(const Key('account_menu_button')));
    await tester.pumpAndSettle();
    for (final key in [
      'account_menu_household',
      'account_menu_reminders',
      'account_menu_link_fridge',
      'account_menu_sign_out',
    ]) {
      expect(
        tester.getSize(find.byKey(Key(key))).height,
        greaterThanOrEqualTo(48),
        reason: key,
      );
    }
  });

  testWidgets('sign out asks first, and Cancel keeps you signed in', (
    tester,
  ) async {
    await pumpMenu(tester);
    await tester.tap(find.byKey(const Key('account_menu_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account_menu_sign_out')));
    await tester.pumpAndSettle();

    expect(find.text('Sign out?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('account_menu_sign_out_cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsNothing);
  });

  testWidgets('the menu fits a 320 px phone', (tester) async {
    await pumpMenu(tester, size: const Size(320, 568));
    await tester.tap(find.byKey(const Key('account_menu_button')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('account_menu_sign_out')), findsOneWidget);
  });

  testWidgets('the menu stays phone width on the web', (tester) async {
    await pumpMenu(tester, size: const Size(1280, 800));
    await tester.tap(find.byKey(const Key('account_menu_button')));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('account_menu_household'))).width,
      lessThanOrEqualTo(560),
    );
  });
}
