import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_fridge/screens/login_screen.dart';
import 'package:smart_fridge/services/auth_service.dart';
import 'package:smart_fridge/utils/auth_validation.dart';

class _FakeAuth implements AuthService {
  String? resetEmail;
  String? resetErrorCode;

  @override
  Future<void> sendPasswordReset(String email) async {
    if (resetErrorCode != null) {
      throw FirebaseAuthException(code: resetErrorCode!);
    }
    resetEmail = email.trim();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(WidgetTester tester, AuthService auth) async {
  await tester.pumpWidget(MaterialApp(home: LoginScreen(authService: auth)));
}

void main() {
  group('Forgot password', () {
    testWidgets('asks for the email first when the box is empty', (
      tester,
    ) async {
      final auth = _FakeAuth();
      await _pump(tester, auth);

      await tester.tap(find.byKey(const Key('forgot_password_button')));
      await tester.pump();

      expect(find.byKey(const Key('login_error_text')), findsOneWidget);
      expect(auth.resetEmail, isNull);
    });

    testWidgets('sends the reset email and says to check the inbox', (
      tester,
    ) async {
      final auth = _FakeAuth();
      await _pump(tester, auth);

      await tester.enterText(
        find.byKey(const Key('login_email_field')),
        ' sam@example.com ',
      );
      await tester.tap(find.byKey(const Key('forgot_password_button')));
      await tester.pumpAndSettle();

      expect(auth.resetEmail, 'sam@example.com');
      expect(find.byKey(const Key('login_info_text')), findsOneWidget);
    });

    testWidgets('shows a readable error when Firebase refuses', (tester) async {
      final auth = _FakeAuth()..resetErrorCode = 'invalid-email';
      await _pump(tester, auth);

      await tester.enterText(
        find.byKey(const Key('login_email_field')),
        'not-an-email',
      );
      await tester.tap(find.byKey(const Key('forgot_password_button')));
      await tester.pumpAndSettle();

      expect(find.text('That email address is not valid'), findsOneWidget);
    });

    testWidgets('is hidden while creating an account', (tester) async {
      await _pump(tester, _FakeAuth());

      await tester.ensureVisible(find.text('New here? Create an account'));
      await tester.tap(find.text('New here? Create an account'));
      await tester.pump();

      expect(find.byKey(const Key('forgot_password_button')), findsNothing);
    });
  });

  group('Form', () {
    testWidgets('README: an empty Log In asks for both boxes', (tester) async {
      await _pump(tester, _FakeAuth());

      await tester.tap(find.byKey(const Key('login_submit_button')));
      await tester.pump();

      expect(
        find.text('Please enter both email and password'),
        findsOneWidget,
      );
    });

    testWidgets('the eye button shows and hides the password', (
      tester,
    ) async {
      await _pump(tester, _FakeAuth());

      TextField password() => tester.widget<TextField>(
        find.byKey(const Key('login_password_field')),
      );
      expect(password().obscureText, isTrue);

      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(password().obscureText, isFalse);
      expect(find.byTooltip('Hide password'), findsOneWidget);
    });
  });

  group('messageForAuthCode', () {
    test('explains a blocked web address', () {
      expect(
        messageForAuthCode('unauthorized-domain'),
        "Google sign-in isn't allowed from this web address yet",
      );
    });

    test('treats the new combined code as a wrong password', () {
      expect(
        messageForAuthCode('invalid-login-credentials'),
        'Incorrect email or password',
      );
    });
  });
}
