import 'package:flutter/material.dart';

import 'login_screen.dart';

/// Design tokens for the FreshTrack welcome screen.
class _Ft {
  static const scaffold = Color(0xFFF3F5FB);
  static const green = Color(0xFF12A45C);
  static const greenDark = Color(0xFF0E7A45);
  static const greenSoft = Color(0xFFE3F1EA);
  static const ink = Color(0xFF0F172A);
  static const inkSoft = Color(0xFF475467);
  static const muted = Color(0xFF7B8598);
  static const mutedLight = Color(0xFFAAB2C2);
  static const border = Color(0xFFEDF0F7);
  static const loginCard = Color(0xFFE7EDFA);
  static const heroTop = Color(0xFFE9EFFB);
  static const heroBottom = Color(0xFFE2F4EB);
  static const iconBlue = Color(0xFFE6F0FA);
  static const iconPeach = Color(0xFFFBE3CF);
  static const iconLilac = Color(0xFFEAE9FB);
}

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
      backgroundColor: _Ft.scaffold,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _TopBar(),
              const SizedBox(height: 18),
              const _HeroCard(),
              const SizedBox(height: 18),
              const _FeatureTile(
                icon: Icons.document_scanner_outlined,
                iconBackground: _Ft.iconBlue,
                iconColor: _Ft.greenDark,
                title: 'Instant Scan & Log',
                subtitle: 'Receipts & barcodes logged in under 2 seconds',
                badgeText: 'AI VISION',
                badgeBackground: _Ft.greenSoft,
                badgeForeground: _Ft.greenDark,
              ),
              const SizedBox(height: 10),
              const _FeatureTile(
                icon: Icons.timer_outlined,
                iconBackground: _Ft.iconPeach,
                iconColor: Color(0xFFB4541A),
                title: 'Predictive Expiry Alerts',
                subtitle: 'Gentle reminders before produce loses crispness',
                badgeText: 'SMART',
                badgeBackground: Color(0xFFFCEAD8),
                badgeForeground: Color(0xFFB4541A),
              ),
              const SizedBox(height: 10),
              const _FeatureTile(
                icon: Icons.restaurant_menu,
                iconBackground: _Ft.iconLilac,
                iconColor: Color(0xFF4B49A8),
                title: 'Waste-Zero Kitchen',
                subtitle: 'Transform fridge remnants into gourmet meals',
                badgeText: 'PANTRY CHEF',
                badgeBackground: Color(0xFFEAE9FB),
                badgeForeground: Color(0xFF4B49A8),
              ),
              const SizedBox(height: 18),
              SizedBox(
                height: 56,
                child: ElevatedButton(
                  onPressed: () => _openLogin(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _Ft.green,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: const [
                      Text(
                        'Get Started',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 8),
                      Icon(Icons.arrow_forward, size: 19),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: _Ft.loginCard,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  onTap: () => _openLogin(context),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    height: 52,
                    alignment: Alignment.center,
                    child: RichText(
                      text: const TextSpan(
                        style: TextStyle(
                          fontSize: 14,
                          color: _Ft.inkSoft,
                          fontWeight: FontWeight.w500,
                        ),
                        children: [
                          TextSpan(text: 'I already have an account  -  '),
                          TextSpan(
                            text: 'Log In',
                            style: TextStyle(
                              color: _Ft.greenDark,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              const _Footer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const _LogoMark(size: 34, radius: 10),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text(
              'FreshTrack',
              style: TextStyle(
                fontSize: 19,
                height: 1.1,
                fontWeight: FontWeight.w800,
                color: _Ft.ink,
                letterSpacing: -0.3,
              ),
            ),
            Text(
              'FRIDGE',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: _Ft.mutedLight,
                letterSpacing: 1.4,
              ),
            ),
          ],
        ),
        const Spacer(),
        SizedBox(
          width: 26,
          height: 30,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              const Align(
                alignment: Alignment.center,
                child: Icon(
                  Icons.notifications_none_rounded,
                  size: 24,
                  color: _Ft.ink,
                ),
              ),
              Positioned(
                right: 1,
                top: 2,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B),
                    shape: BoxShape.circle,
                    border: Border.all(color: _Ft.scaffold, width: 1.5),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _Ft.loginCard,
            border: Border.all(color: Colors.white, width: 2),
          ),
          alignment: Alignment.center,
          // TODO(#5): show the signed-in household member's avatar.
          child: const Icon(Icons.person, size: 20, color: _Ft.muted),
        ),
      ],
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_Ft.heroTop, Color(0xFFEDF2FA), _Ft.heroBottom],
        ),
      ),
      child: Column(
        children: [
          SizedBox(
            width: 88,
            height: 88,
            child: Stack(
              children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x0F0F172A),
                        blurRadius: 16,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: const _LogoMark(size: 44, radius: 12),
                ),
                Positioned(
                  right: 2,
                  bottom: 6,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: _Ft.green,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(Icons.eco, size: 13, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: _Ft.green,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                const Text(
                  'SMART BIOPHILIC TELEMETRY',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.9,
                    color: _Ft.inkSoft,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          RichText(
            textAlign: TextAlign.center,
            text: const TextSpan(
              style: TextStyle(
                fontSize: 30,
                height: 1.15,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.8,
                color: _Ft.ink,
              ),
              children: [
                TextSpan(text: 'Keep Food Fresh,\n'),
                TextSpan(
                  text: 'Waste Less',
                  style: TextStyle(color: _Ft.greenDark),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Smart inventory tracking & proactive expiration alerts synced with your kitchen.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, height: 1.45, color: _Ft.inkSoft),
          ),
          const SizedBox(height: 18),
          const _HeroImage(),
        ],
      ),
    );
  }
}

/// Crisper-zone preview. The mock uses a photo of the fridge interior; we do
/// not have that asset yet, so this renders the telemetry chrome over a
/// placeholder. TODO(#13): swap in the real camera still once scanning lands.
class _HeroImage extends StatelessWidget {
  const _HeroImage();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFFCFE7DC), Color(0xFFB7D9CB)],
                ),
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.kitchen_outlined,
                size: 56,
                color: Colors.white70,
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00101828), Color(0xE6101828)],
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: const BoxDecoration(
                        color: _Ft.green,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.thermostat,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Text(
                            'CRISPER ZONE',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.1,
                              color: Colors.white70,
                            ),
                          ),
                          SizedBox(height: 2),
                          // TODO(#20): bind to live telemetry from the device.
                          Text(
                            '37 F  -  94% Fresh',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Online',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({
    required this.icon,
    required this.iconBackground,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.badgeText,
    required this.badgeBackground,
    required this.badgeForeground,
  });

  final IconData icon;
  final Color iconBackground;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String badgeText;
  final Color badgeBackground;
  final Color badgeForeground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _Ft.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: iconBackground,
              borderRadius: BorderRadius.circular(13),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 22, color: iconColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: _Ft.ink,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: badgeBackground,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: badgeForeground,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: _Ft.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: const [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.eco_outlined, size: 13, color: _Ft.muted),
            SizedBox(width: 6),
            Flexible(
              // TODO(#19): compute from items actually marked as used up.
              child: Text(
                'Saving an estimated 14.2 lbs food waste / month',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _Ft.muted,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: 6),
        Text(
          'FreshTrack OS v2.4.0  -  Build 8402',
          style: TextStyle(
            fontSize: 11,
            color: _Ft.mutedLight,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// The small leaf mark used in the app bar and the hero badge.
class _LogoMark extends StatelessWidget {
  const _LogoMark({required this.size, required this.radius});

  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: _Ft.greenSoft,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: _Ft.green.withValues(alpha: 0.35)),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.energy_savings_leaf_outlined,
        size: size * 0.58,
        color: _Ft.greenDark,
      ),
    );
  }
}
