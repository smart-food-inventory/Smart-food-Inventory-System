import 'package:flutter/material.dart';

/// FreshTrack design tokens, shared by every screen built from the hi-fi
/// mockups (Welcome, Log In, Fridge Inventory, Scan & Add, Shopping,
/// Calendar).
class Ft {
  Ft._();

  static const scaffold = Color(0xFFF3F5FB);
  static const card = Colors.white;
  static const green = Color(0xFF12A45C);
  static const greenDark = Color(0xFF0E7A45);
  static const greenSoft = Color(0xFFE3F1EA);

  /// Deep green behind the Fridge summary: the one dark surface in the app.
  static const forest = Color(0xFF0D3B2B);
  static const mint = Color(0xFF86E3B0);
  static const coral = Color(0xFFFF9383);
  static const honey = Color(0xFFFFCB6B);
  static const ink = Color(0xFF0F172A);
  static const inkSoft = Color(0xFF475467);
  static const muted = Color(0xFF5F6B7E);
  static const mutedLight = Color(0xFFAAB2C2);
  static const border = Color(0xFFE3E8F2);
  static const borderSoft = Color(0xFFEDF0F7);
  static const field = Color(0xFFF1F4FA);
  static const blueSoft = Color(0xFFE7EDFA);

  static const warn = Color(0xFF974512);
  static const warnSoft = Color(0xFFFCEAD8);
  static const danger = Color(0xFFB42318);
  static const dangerSoft = Color(0xFFFDE7E5);
  static const amber = Color(0xFFF59E0B);

  /// Produce that is ripe: still good, but next in line after "fresh".
  static const teal = Color(0xFF0F766E);
  static const tealSoft = Color(0xFFDDF3EF);

  /// The typeface from the hi-fi mockups, bundled in assets/fonts.
  static const fontFamily = 'PlusJakartaSans';

  static const radius = 16.0;
  static const radiusSmall = 12.0;

  static const cardShadow = [
    BoxShadow(color: Color(0x0D0F172A), blurRadius: 12, offset: Offset(0, 4)),
  ];

  static const heading = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w800,
    color: ink,
    letterSpacing: -0.4,
  );

  static const sectionTitle = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w700,
    color: ink,
  );

  static const eyebrow = TextStyle(
    fontSize: 10.5,
    fontWeight: FontWeight.w700,
    color: greenDark,
    letterSpacing: 1.2,
  );

  static const label = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    color: inkSoft,
  );

  /// Rounded filled input used for every text field in the design.
  static InputDecoration input({String? hint, IconData? icon, Widget? suffix}) {
    OutlineInputBorder outline(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
          borderSide: BorderSide(color: color, width: width),
        );

    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: muted, fontSize: 14),
      prefixIcon: icon == null ? null : Icon(icon, size: 20, color: muted),
      suffixIcon: suffix,
      filled: true,
      fillColor: field,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: outline(Colors.transparent),
      enabledBorder: outline(Colors.transparent),
      focusedBorder: outline(green, 1.6),
      errorBorder: outline(danger),
    );
  }
}

/// App-wide theme so screens that are not redesigned yet (Shopping,
/// Calendar) still pick up the FreshTrack colours and shapes.
ThemeData freshTrackTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: Ft.green,
    primary: Ft.green,
    surface: Ft.scaffold,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: Ft.fontFamily,
    colorScheme: scheme,
    scaffoldBackgroundColor: Ft.scaffold,
    appBarTheme: const AppBarTheme(
      backgroundColor: Ft.scaffold,
      foregroundColor: Ft.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: Ft.fontFamily,
        fontSize: 19,
        fontWeight: FontWeight.w800,
        color: Ft.ink,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      color: Ft.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Ft.radius),
        side: const BorderSide(color: Ft.borderSoft),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: Ft.green,
        foregroundColor: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Ft.field,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        borderSide: BorderSide.none,
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
