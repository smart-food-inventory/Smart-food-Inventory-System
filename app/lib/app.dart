import 'package:flutter/material.dart';

import 'screens/home_shell.dart';
import 'screens/welcome_screen.dart';
import 'services/auth_service.dart';
import 'services/household_service.dart';
import 'services/user_db.dart';
import 'theme/freshtrack.dart';
import 'widgets/expiry_reminders.dart';

class SmartFridgeApp extends StatelessWidget {
  const SmartFridgeApp({super.key, this.authService});

  final AuthService? authService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Smart Fridge',
      theme: freshTrackTheme(),
      home: AuthGate(authService: authService),
    );
  }
}

/// Decides what the app opens on.
///
/// While Firebase restores a cached session we show a spinner rather than
/// flashing the Welcome screen at someone who is already signed in. Signing
/// out anywhere in the app returns here automatically.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, this.authService});

  final AuthService? authService;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthService _auth = widget.authService ?? AuthService();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: _auth.authStateChanges,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            backgroundColor: Ft.scaffold,
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final user = snapshot.data;
        if (user != null) return HouseholdGate(uid: user.uid);
        return const WelcomeScreen();
      },
    );
  }
}

/// Works out which household's fridge to show (#5), then shows it.
///
/// Rebuilds the whole signed-in app when the user joins or leaves a
/// household, so every screen switches to the new inventory at once.
class HouseholdGate extends StatefulWidget {
  const HouseholdGate({super.key, required this.uid, this.householdIds});

  final String uid;

  /// For tests; defaults to the database's `memberships/<uid>`.
  final Stream<String>? householdIds;

  @override
  State<HouseholdGate> createState() => _HouseholdGateState();
}

class _HouseholdGateState extends State<HouseholdGate> {
  late final Stream<String> _ids = widget.householdIds ?? _watch();

  Stream<String> _watch() {
    try {
      return HouseholdService().watchHouseholdId(widget.uid);
    } catch (_) {
      return Stream.value(widget.uid);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<String>(
      stream: _ids,
      builder: (context, snapshot) {
        // Offline with nothing cached: fall back to the user's own space
        // rather than spinning forever.
        final id = snapshot.data ?? (snapshot.hasError ? widget.uid : null);
        if (id == null) {
          return const Scaffold(
            backgroundColor: Ft.scaffold,
            body: Center(child: CircularProgressIndicator()),
          );
        }
        setHouseholdId(id);
        return KeyedSubtree(
          key: ValueKey(id),
          child: const ExpiryReminders(child: HomeShell()),
        );
      },
    );
  }
}
