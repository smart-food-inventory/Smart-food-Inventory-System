import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/freshtrack.dart';
import '../utils/auth_validation.dart';
import '../widgets/freshtrack_chrome.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.authService});

  /// Injectable so widget tests can supply a fake.
  final AuthService? authService;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final AuthService _auth = widget.authService ?? AuthService();

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _busy = false;
  bool _obscure = true;
  bool _registerMode = false;
  String? _error;
  String? _info;

  /// Which boxes were empty on the last Log In tap, so they get a red
  /// outline next to the "Please enter both..." message.
  bool _emailMissing = false;
  bool _passwordMissing = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _runGuarded(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await action();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = messageForAuthCode(e.code));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not sign you in. Please try again');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitEmail() async {
    final email = _emailController.text;
    final password = _passwordController.text;

    final formError = validateLoginForm(email, password);
    if (formError != null) {
      setState(() {
        _error = formError;
        _info = null;
        _emailMissing = email.trim().isEmpty;
        _passwordMissing = password.isEmpty;
      });
      return;
    }

    await _runGuarded(() async {
      if (_registerMode) {
        await _auth.registerWithEmail(email, password);
      } else {
        await _auth.signInWithEmail(email, password);
      }
    });
  }

  Future<void> _submitGoogle() => _runGuarded(_auth.signInWithGoogle);
  Future<void> _resetPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() {
        _info = null;
        _error = 'Enter your email above, then tap "Forgot password?"';
        _emailMissing = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await _auth.sendPasswordReset(email);
      if (mounted) {
        setState(
          () => _info =
              'If $email has an account, a reset link is on its way. Check your inbox and spam folder.',
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.code == 'invalid-email'
              ? 'That email address is not valid'
              : messageForAuthCode(e.code),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not send the reset email. Please try again',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleMode() {
    setState(() {
      _registerMode = !_registerMode;
      _error = null;
      _info = null;
      _emailMissing = false;
      _passwordMissing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ft.scaffold,
      appBar: AppBar(backgroundColor: Ft.scaffold),
      body: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: ConstrainedBox(
              // Phone-width card on tablets and the web.
              constraints: const BoxConstraints(maxWidth: 440),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: FreshTrackLogo(size: 52)),
                    const SizedBox(height: 14),
                    Semantics(
                      header: true,
                      child: Text(
                        _registerMode
                            ? 'Set up your household'
                            : 'Welcome back',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 26,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          color: Ft.ink,
                          letterSpacing: -0.6,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Everyone in the house shares one inventory.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: Ft.muted,
                      ),
                    ),
                    const SizedBox(height: 20),
                    _buildFormCard(),
                    const SizedBox(height: 18),
                    const Row(
                      children: [
                        Expanded(child: Divider(color: Ft.border)),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            'or',
                            style: TextStyle(color: Ft.muted, fontSize: 12.5),
                          ),
                        ),
                        Expanded(child: Divider(color: Ft.border)),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 52,
                      child: OutlinedButton.icon(
                        key: const Key('google_signin_button'),
                        onPressed: _busy ? null : _submitGoogle,
                        icon: const ExcludeSemantics(
                          child: Text(
                            'G',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF4285F4),
                            ),
                          ),
                        ),
                        label: const Text(
                          'Continue with Google',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Ft.ink,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Ft.card,
                          side: const BorderSide(color: Ft.border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              Ft.radiusSmall,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      key: const Key('login_mode_toggle'),
                      onPressed: _busy ? null : _toggleMode,
                      style: TextButton.styleFrom(
                        foregroundColor: Ft.greenDark,
                        minimumSize: const Size(48, 48),
                      ),
                      child: Text(
                        _registerMode
                            ? 'I already have an account'
                            : 'New here? Create an account',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// White card holding the email and password boxes, the messages and
  /// the main button.
  Widget _buildFormCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Ft.borderSoft),
        boxShadow: Ft.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _labelled(
            'Email',
            TextField(
              key: const Key('login_email_field'),
              controller: _emailController,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              onChanged: (_) {
                if (_emailMissing) setState(() => _emailMissing = false);
              },
              decoration: _decoration(
                hint: 'you@example.com',
                icon: Icons.mail_outline,
                missing: _emailMissing,
              ),
            ),
          ),
          const SizedBox(height: 14),
          _labelled(
            'Password',
            TextField(
              key: const Key('login_password_field'),
              controller: _passwordController,
              enabled: !_busy,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              autofillHints: [
                _registerMode
                    ? AutofillHints.newPassword
                    : AutofillHints.password,
              ],
              onChanged: (_) {
                if (_passwordMissing) {
                  setState(() => _passwordMissing = false);
                }
              },
              onSubmitted: (_) => _submitEmail(),
              decoration: _decoration(
                hint: _registerMode ? 'At least 6 characters' : 'Password',
                icon: Icons.lock_outline,
                missing: _passwordMissing,
                suffix: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                    color: Ft.muted,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
          ),
          if (!_registerMode)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('forgot_password_button'),
                onPressed: _busy ? null : _resetPassword,
                style: TextButton.styleFrom(
                  foregroundColor: Ft.greenDark,
                  minimumSize: const Size(48, 48),
                ),
                child: const Text(
                  'Forgot password?',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            )
          else
            const SizedBox(height: 14),
          if (_info != null) ...[
            _message(
              text: _info!,
              textKey: const Key('login_info_text'),
              icon: Icons.mark_email_read_outlined,
              color: Ft.greenDark,
              background: Ft.greenSoft,
            ),
            const SizedBox(height: 12),
          ],
          if (_error != null) ...[
            _message(
              text: _error!,
              textKey: const Key('login_error_text'),
              icon: Icons.error_outline,
              color: Ft.danger,
              background: Ft.dangerSoft,
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 4),
          SizedBox(
            height: 52,
            child: ElevatedButton(
              key: const Key('login_submit_button'),
              onPressed: _busy ? null : _submitEmail,
              style: ElevatedButton.styleFrom(
                disabledBackgroundColor: Ft.green.withValues(alpha: 0.55),
                disabledForegroundColor: Colors.white,
              ),
              child: _busy
                  ? const Semantics(
                      label: 'Please wait',
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                    )
                  : Text(
                      _registerMode ? 'Create account' : 'Log In',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// Label above a box. Merged with it so a screen reader says "Email"
  /// when the box is focused.
  Widget _labelled(String label, Widget field) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: Ft.label),
          const SizedBox(height: 6),
          field,
        ],
      ),
    );
  }

  /// The theme's input, outlined in red when it was left empty.
  InputDecoration _decoration({
    required String hint,
    required IconData icon,
    required bool missing,
    Widget? suffix,
  }) {
    final decoration = Ft.input(hint: hint, icon: icon, suffix: suffix);
    if (!missing) return decoration;
    final red = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Ft.radiusSmall),
      borderSide: const BorderSide(color: Ft.danger, width: 1.4),
    );
    return decoration.copyWith(enabledBorder: red, focusedBorder: red);
  }

  Widget _message({
    required String text,
    required Key textKey,
    required IconData icon,
    required Color color,
    required Color background,
  }) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                key: textKey,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
