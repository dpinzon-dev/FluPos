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

const appThemeColors = {
  'wine': (name: 'Vinotinto de Odoo', seed: Color(0xFF682F4D)),
  'blue': (name: 'Azul', seed: Color(0xFF2455A4)),
  'green': (name: 'Verde', seed: Color(0xFF21613A)),
  'teal': (name: 'Turquesa', seed: Color(0xFF006B63)),
  'purple': (name: 'Violeta', seed: Color(0xFF6941A5)),
  'orange': (name: 'Naranja', seed: Color(0xFF914800)),
};

ThemeData appTheme(Brightness brightness, {String color = 'wine'}) {
  final seed = (appThemeColors[color] ?? appThemeColors['wine']!).seed;
  final colors = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
    primary: brightness == Brightness.light ? seed : null,
    onPrimary: brightness == Brightness.light ? Colors.white : null,
  );
  return ThemeData(
    colorScheme: colors,
    cardTheme: const CardThemeData(elevation: 0, margin: EdgeInsets.zero),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
  );
}
