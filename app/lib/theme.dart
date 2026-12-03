/// Design tokens + ThemeData builders.
///
/// The rules behind these values live in docs/DESIGN.md. Summary:
/// flat surfaces, 1px hairlines instead of shadows, one amber accent,
/// green is reserved for "connected", monospace wherever machines speak.
library;

import 'package:flutter/material.dart';

/// Bundle RobotoMono via pubspec (commented block there) to activate real
/// monospace everywhere; these fallbacks cover dev builds meanwhile.
const String kFontMono = 'RobotoMono';

List<String> get _monoFallback => const [
      'Menlo',
      'DejaVu Sans Mono',
      'monospace',
    ];

TextStyle monoStyle(
  Color color, {
  double size = 13,
  FontWeight weight = FontWeight.w500,
}) =>
    TextStyle(
      fontFamily: kFontMono,
      fontFamilyFallback: _monoFallback,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: 1.25,
    );

class _Scheme {
  const _Scheme({
    required this.bg,
    required this.surface,
    required this.elevated,
    required this.hairline,
    required this.text,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.ok,
    required this.err,
  });

  final Color bg;
  final Color surface;
  final Color elevated;
  final Color hairline;
  final Color text;
  final Color muted;
  final Color accent;
  final Color onAccent;
  final Color ok;
  final Color err;
}

const _dark = _Scheme(
  bg: Color(0xFF0F1215),
  surface: Color(0xFF151A1E),
  elevated: Color(0xFF1C2227),
  hairline: Color(0xFF262D33),
  text: Color(0xFFE8EAED),
  muted: Color(0xFF8D979F),
  accent: Color(0xFFE2B341),
  onAccent: Color(0xFF171003),
  ok: Color(0xFF4EC98B),
  err: Color(0xFFE5645A),
);

const _light = _Scheme(
  bg: Color(0xFFF6F5F2),
  surface: Color(0xFFFFFFFF),
  elevated: Color(0xFFEFF0EC),
  hairline: Color(0xFFE4E2DC),
  text: Color(0xFF212529),
  muted: Color(0xFF6C757D),
  accent: Color(0xFF9A6D00),
  onAccent: Color(0xFFFFFFFF),
  ok: Color(0xFF1E7B4F),
  err: Color(0xFFB3261E),
);

ThemeData buildDarkTheme() => _theme(_dark);
ThemeData buildLightTheme() => _theme(_light);

ThemeData _theme(_Scheme c) {
  final isDark = c.bg.computeLuminance() < 0.5;
  final scheme = ColorScheme(
    brightness: isDark ? Brightness.dark : Brightness.light,
    primary: c.accent,
    onPrimary: c.onAccent,
    secondary: c.elevated,
    onSecondary: c.text,
    error: c.err,
    onError: Colors.white,
    surface: c.surface,
    onSurface: c.text,
    outline: c.hairline,
    outlineVariant: c.hairline,
    surfaceContainerHighest: c.elevated,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 16,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: c.text,
        letterSpacing: -0.2,
      ),
    ),
    dividerTheme: DividerThemeData(color: c.hairline, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: c.muted, size: 22),
    textTheme: TextTheme(
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: c.text,
        letterSpacing: -0.3,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: c.text,
        letterSpacing: -0.2,
      ),
      bodyMedium: TextStyle(fontSize: 14, color: c.text, height: 1.4),
      bodySmall: TextStyle(fontSize: 12.5, color: c.muted, height: 1.35),
      labelSmall: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.8,
        color: c.muted,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      fillColor: c.surface,
      filled: true,
      isDense: true,
      hintStyle: TextStyle(color: c.muted, fontSize: 14),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c.accent, width: 1.5),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 62,
      backgroundColor: c.bg,
      indicatorColor: c.elevated,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.muted),
      ),
      iconTheme: WidgetStatePropertyAll(IconThemeData(color: c.text, size: 22)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.muted,
      titleTextStyle: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w500,
        color: c.text,
      ),
      subtitleTextStyle: TextStyle(fontSize: 12.5, color: c.muted, height: 1.3),
      visualDensity: const VisualDensity(horizontal: -2, vertical: -1),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        minimumSize: const Size(64, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        side: BorderSide(color: c.hairline),
        minimumSize: const Size(64, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.accent,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.elevated,
      contentTextStyle: TextStyle(color: c.text, fontSize: 13.5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titleTextStyle: TextStyle(
        fontSize: 16.5,
        fontWeight: FontWeight.w600,
        color: c.text,
      ),
      contentTextStyle: TextStyle(fontSize: 14, color: c.text, height: 1.4),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.elevated,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: TextStyle(color: c.text, fontSize: 14),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? c.accent : c.hairline,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? c.onAccent : c.muted,
      ),
      trackOutlineColor: const WidgetStatePropertyAll<Color>(
        Colors.transparent,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.accent,
      linearTrackColor: c.hairline,
    ),
  );
}
