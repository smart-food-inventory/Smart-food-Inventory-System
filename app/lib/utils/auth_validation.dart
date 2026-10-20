/// Pure validation and error-message mapping for the login form.
///
/// Deliberately free of Flutter and Firebase imports so it can be unit tested
/// without a Firebase app or a widget tree.
library;

/// Returns an error message when the login form is not fillable, or null when
/// it is safe to attempt a sign-in.
///
/// README sad path: GIVEN I am on the Login-Screen, WHEN I leave any input box
/// empty AND I tap "Log In", THEN I should see
/// "Please enter both email and password".
String? validateLoginForm(String email, String password) {
  if (email.trim().isEmpty || password.isEmpty) {
    return 'Please enter both email and password';
  }
  return null;
}

/// Maps a FirebaseAuthException code to a message safe to show a user.
///
/// README sad path: GIVEN a registered email AND a wrong password, THEN I
/// should see "Incorrect email or password".
///
/// Every credential failure collapses to that one string on purpose: saying
/// "no account with that email" would let anyone probe which addresses are
/// registered.
String messageForAuthCode(String code) {
  switch (code) {
    case 'invalid-credential':
    case 'invalid-email':
    case 'user-not-found':
    case 'wrong-password':
    case 'invalid-login-credentials':
      return 'Incorrect email or password';
    case 'user-disabled':
      return 'That account has been disabled';
    case 'too-many-requests':
      return 'Too many attempts. Try again in a few minutes';
    case 'network-request-failed':
      return 'No connection. Check your network and try again';
    case 'email-already-in-use':
      return 'That email already has an account. Try logging in';
    case 'weak-password':
      return 'Password must be at least 6 characters';
    case 'unauthorized-domain':
      return "Google sign-in isn't allowed from this web address yet";
    case 'operation-not-allowed':
      return 'This sign-in method is turned off for the app';
    case 'popup-blocked':
      return 'Allow pop-ups for this site, then try again';
    case 'missing-email':
      return 'Enter your email first';
    case 'popup-closed-by-user':
    case 'cancelled':
      return 'Sign-in cancelled';
    default:
      return 'Could not sign you in. Please try again';
  }
}
