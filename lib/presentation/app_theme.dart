import 'package:flutter/material.dart';

enum AppAccent { cash, bank, discount, change }

typedef AccentColors = ({Color background, Color foreground, Color border});

AccentColors appAccent(BuildContext context, AppAccent accent) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (accent == AppAccent.change) {
    return (
      background: dark ? const Color(0xFF473600) : const Color(0xFFFFE9A3),
      foreground: dark ? const Color(0xFFFFEDA5) : const Color(0xFF503B00),
      border: dark ? const Color(0xFFFFCA28) : const Color(0xFF9B7000),
    );
  }
  if (accent == AppAccent.discount) {
    return (
      background: dark ? const Color(0xFF4F2900) : const Color(0xFFFFF0DF),
      foreground: dark ? const Color(0xFFFFDDB7) : const Color(0xFF7A3B00),
      border: dark ? const Color(0xFFFFB74D) : const Color(0xFFA45200),
    );
  }
  final swatch = switch (accent) {
    AppAccent.cash => Colors.green,
    AppAccent.bank => Colors.blue,
    AppAccent.discount => Colors.orange,
    AppAccent.change => Colors.amber,
  };
  return (
    background: dark ? swatch.shade900 : swatch.shade50,
    foreground: dark ? swatch.shade100 : swatch.shade900,
    border: dark ? swatch.shade300 : swatch.shade700,
  );
}

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF682F4D),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFFF4B4D3) : const Color(0xFF682F4D),
        onPrimary: dark ? const Color(0xFF481831) : Colors.white,
        secondary: dark ? const Color(0xFF78D8C4) : const Color(0xFF006B63),
        onSecondary: dark ? const Color(0xFF00382F) : Colors.white,
        secondaryContainer: dark
            ? const Color(0xFF154F46)
            : const Color(0xFFCDEFE7),
        onSecondaryContainer: dark
            ? const Color(0xFFB3F3E3)
            : const Color(0xFF083C36),
        tertiary: dark ? const Color(0xFFACC7FF) : const Color(0xFF2455A4),
        onTertiary: dark ? const Color(0xFF002D64) : Colors.white,
        tertiaryContainer: dark
            ? const Color(0xFF1F3E6D)
            : const Color(0xFFDCE7FF),
        onTertiaryContainer: dark
            ? const Color(0xFFD8E5FF)
            : const Color(0xFF0C2F68),
        surface: dark ? const Color(0xFF151B23) : Colors.white,
        onSurface: dark ? const Color(0xFFEEF2F6) : const Color(0xFF19232D),
        onSurfaceVariant: dark
            ? const Color(0xFFBECCD8)
            : const Color(0xFF465767),
        surfaceContainerLowest: dark ? const Color(0xFF10151C) : Colors.white,
        surfaceContainerLow: dark
            ? const Color(0xFF1C2530)
            : const Color(0xFFF2F5F8),
        surfaceContainer: dark
            ? const Color(0xFF232E3B)
            : const Color(0xFFEAF0F4),
        surfaceContainerHigh: dark
            ? const Color(0xFF2B3847)
            : const Color(0xFFE3EAF0),
        surfaceContainerHighest: dark
            ? const Color(0xFF344354)
            : const Color(0xFFDCE4ED),
        outline: dark ? const Color(0xFF93A5B7) : const Color(0xFF667585),
        outlineVariant: dark
            ? const Color(0xFF445566)
            : const Color(0xFFBECAD5),
        surfaceTint: Colors.transparent,
      );
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: dark
        ? const Color(0xFF151B23)
        : const Color(0xFFF6F8FB),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surface,
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: const OutlineInputBorder(),
      filled: true,
      fillColor: colors.surface,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.tertiaryContainer,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.secondary,
      foregroundColor: colors.onSecondary,
    ),
  );
}
