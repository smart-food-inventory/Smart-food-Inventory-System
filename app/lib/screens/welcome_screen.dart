import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';
import '../widgets/freshtrack_chrome.dart';
import 'login_screen.dart';

/// First screen for someone who is not signed in: what FreshTrack does and
/// two ways into the Login-Screen.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  /// Both buttons land on the Login-Screen, which offers email sign-in,
  /// account creation and Google. AuthGate swaps this screen out for the
  /// inventory as soon as a user exists.
  void _openLogin(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ft.scaffold,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: ConstrainedBox(
              // Keeps the column phone-width on tablets and the web.
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Brand(),
                  const SizedBox(height: 20),
                  const _Hero(),
                  const SizedBox(height: 16),
                  const _Features(),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      key: const Key('welcome_get_started'),
                      onPressed: () => _openLogin(context),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              'Get started',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          SizedBox(width: 8),
                          Icon(Icons.arrow_forward, size: 19),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 52,
                    child: OutlinedButton(
                      key: const Key('welcome_sign_in'),
                      onPressed: () => _openLogin(context),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Ft.card,
                        foregroundColor: Ft.ink,
                        side: const BorderSide(color: Ft.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Ft.radiusSmall),
                        ),
                      ),
                      child: const Text(
                        'Sign in',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'One shared fridge for everyone in your home.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: Ft.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Logo and wordmark, same as the signed-in top bar.
class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return const Semantics(
      header: true,
      label: 'FreshTrack',
      excludeSemantics: true,
      child: Row(
        children: [
          FreshTrackLogo(size: 40),
          SizedBox(width: 10),
          Flexible(
            child: Text(
              'FreshTrack',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Ft.ink,
                letterSpacing: -0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The dark green panel, in the style of the Fridge summary.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
      decoration: BoxDecoration(
        color: Ft.forest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SMART FRIDGE INVENTORY',
            style: Ft.eyebrow.copyWith(color: Ft.mint),
          ),
          const SizedBox(height: 10),
          const Semantics(
            header: true,
            child: Text(
              'Keep food fresh.\nWaste less.',
              style: TextStyle(
                fontSize: 30,
                height: 1.12,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: -0.8,
              ),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Know what is in your fridge and use it before it goes off.',
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w500,
              color: Color(0xE6FFFFFF),
            ),
          ),
          const SizedBox(height: 18),
          // Same colours as the split bar on the Fridge screen, as a hint
          // of what the summary looks like once items are added.
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: const SizedBox(
                height: 8,
                child: Row(
                  children: [
                    Expanded(flex: 6, child: ColoredBox(color: Ft.mint)),
                    SizedBox(width: 3),
                    Expanded(flex: 2, child: ColoredBox(color: Ft.honey)),
                    SizedBox(width: 3),
                    Expanded(child: ColoredBox(color: Ft.coral)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Features extends StatelessWidget {
  const _Features();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: Ft.card,
        borderRadius: BorderRadius.circular(Ft.radius),
        border: Border.all(color: Ft.borderSoft),
        boxShadow: Ft.cardShadow,
      ),
      child: const Column(
        children: [
          _Feature(
            icon: Icons.qr_code_scanner,
            background: Ft.greenSoft,
            foreground: Ft.greenDark,
            title: 'Scan barcodes',
            subtitle: 'Name and photo filled in for you',
          ),
          Divider(height: 1, color: Ft.borderSoft),
          _Feature(
            icon: Icons.document_scanner_outlined,
            background: Ft.warnSoft,
            foreground: Ft.warn,
            title: 'Read expiration dates',
            subtitle: 'Point the camera at the label, no typing',
          ),
          Divider(height: 1, color: Ft.borderSoft),
          _Feature(
            icon: Icons.thermostat_outlined,
            background: Ft.blueSoft,
            foreground: Ft.inkSoft,
            title: 'Fridge climate',
            subtitle: 'Temperature and humidity from the fridge sensor',
          ),
        ],
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({
    required this.icon,
    required this.background,
    required this.foreground,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color background;
  final Color foreground;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(Ft.radiusSmall),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 22, color: foreground),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Ft.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: Ft.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
