import 'package:material_ui/material_ui.dart';

/// Look taken from Wispr Flow: warm paper, ink, serif display type
/// (EB Garamond), clean sans for the UI (Figtree), one soft lilac accent.
class Palette {
  const Palette({
    required this.bg,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.line,
    required this.accent,
    required this.accentInk,
    required this.danger,
  });
  final Color bg, surface, ink, muted, line, accent, accentInk, danger;

  static const light = Palette(
    bg: Color(0xFFFAF8F3),
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF1B1A17),
    muted: Color(0xFF77736A),
    line: Color(0xFFE9E5DB),
    accent: Color(0xFFE6DDFB),
    accentInk: Color(0xFF5B45A8),
    danger: Color(0xFFB4412F),
  );

  static const dark = Palette(
    bg: Color(0xFF151412),
    surface: Color(0xFF1E1D1A),
    ink: Color(0xFFF2EFE7),
    muted: Color(0xFF9C978C),
    line: Color(0xFF2E2C28),
    accent: Color(0xFF3A3152),
    accentInk: Color(0xFFCBB9FF),
    danger: Color(0xFFE07A66),
  );

  static Palette of(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? dark : light;
}

ThemeData buildTheme(Brightness b) {
  final p = b == Brightness.dark ? Palette.dark : Palette.light;
  final base = ThemeData(
    useMaterial3: true,
    brightness: b,
    fontFamily: 'Figtree',
    scaffoldBackgroundColor: p.bg,
    colorScheme: ColorScheme.fromSeed(
      seedColor: p.accentInk,
      brightness: b,
      surface: p.bg,
      onSurface: p.ink,
      primary: p.ink,
      onPrimary: p.bg,
      secondary: p.accentInk,
      error: p.danger,
    ),
    dividerColor: p.line,
    splashFactory: InkRipple.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink),
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.ink, width: 1.2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.ink,
        foregroundColor: p.bg,
        minimumSize: const Size(0, 48),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: 'Figtree',
          fontWeight: FontWeight.w600,
          fontSize: 15,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        side: BorderSide(color: p.line),
        minimumSize: const Size(0, 44),
        shape: const StadiumBorder(),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.ink,
      contentTextStyle: TextStyle(color: p.bg, fontFamily: 'Figtree'),
    ),
  );
}

/// Serif display style ("Flow" headline look).
TextStyle display(BuildContext c, {double size = 34}) => TextStyle(
  fontFamily: 'EBGaramond',
  fontSize: size,
  height: 1.1,
  fontWeight: FontWeight.w400,
  color: Palette.of(c).ink,
  letterSpacing: -0.3,
);
