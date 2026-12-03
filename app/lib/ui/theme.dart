import 'package:material_ui/material_ui.dart';

/// Dark look of the old Plauder app (Tauri, src/): near-black background,
/// thin grey borders, one teal accent.
class Palette {
  const Palette._();
  static const bg = Color(0xFF0A0A0A);
  static const surface = Color(0xFF111111);
  static const raised = Color(0xFF171717);
  static const line = Color(0xFF262626);
  static const ink = Color(0xFFEDEDED);
  static const muted = Color(0xFF8B8B8B);
  static const faint = Color(0xFF5C5C5C);
  static const accent = Color(0xFF2DD4BF);
  static const onAccent = Color(0xFF042F2E);
  static const danger = Color(0xFFF87171);
  static const dangerBg = Color(0x33EF4444);
  static const added = Color(0xFF5EEAD4);
  static const addedBg = Color(0x33134E4A);
  static const warn = Color(0xFFF59E0B);
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: 'Figtree',
    scaffoldBackgroundColor: Palette.bg,
    colorScheme: const ColorScheme.dark(
      surface: Palette.bg,
      onSurface: Palette.ink,
      primary: Palette.accent,
      onPrimary: Palette.onAccent,
      secondary: Palette.accent,
      error: Palette.danger,
    ),
    dividerColor: Palette.line,
    splashFactory: InkRipple.splashFactory,
  );
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: Palette.line),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: Palette.ink,
      displayColor: Palette.ink,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Palette.surface,
      isDense: true,
      hintStyle: const TextStyle(color: Palette.faint),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: Palette.accent),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Palette.accent,
        foregroundColor: Palette.onAccent,
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(
          fontFamily: 'Figtree',
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Palette.ink,
        backgroundColor: Palette.raised,
        side: const BorderSide(color: Palette.line),
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontFamily: 'Figtree', fontSize: 13),
      ),
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStateProperty.all(Palette.line),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? Palette.onAccent : Palette.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? Palette.accent : Palette.raised,
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Palette.raised,
      contentTextStyle: TextStyle(color: Palette.ink, fontFamily: 'Figtree'),
    ),
  );
}

/// Small uppercase section label ("WHISPER (RAW)").
const labelStyle = TextStyle(
  color: Palette.muted,
  fontSize: 11,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.6,
);

BoxDecoration card({Color color = Palette.surface}) => BoxDecoration(
  color: color,
  borderRadius: BorderRadius.circular(12),
  border: Border.all(color: Palette.line),
);
