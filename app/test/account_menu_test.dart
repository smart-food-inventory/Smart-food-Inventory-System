import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/widgets/account_menu.dart';

void main() {
  testWidgets(
    'tapping the avatar shows Household, Link fridge screen and Sign out',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: AccountMenuButton())),
        ),
      );

      await tester.tap(find.byKey(const Key('account_menu_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('account_menu_household')), findsOneWidget);
      expect(find.byKey(const Key('account_menu_reminders')), findsOneWidget);
      expect(find.byKey(const Key('account_menu_link_fridge')), findsOneWidget);
      expect(find.byKey(const Key('account_menu_sign_out')), findsOneWidget);
    },
  );
}
