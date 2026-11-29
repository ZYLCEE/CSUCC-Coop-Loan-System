import 'package:flutter/material.dart';

abstract final class CoopColors {
  static const forest = Color(0xFF003F2E);
  static const primary = Color(0xFF005A3C);
  static const deep = Color(0xFF003E2B);
  static const sunshine = Color(0xFFFFDA00);
  static const page = Color(0xFFF5F6F8);
  static const ink = Color(0xFF17212F);
  static const secondaryInk = Color(0xFF64748B);
  static const border = Color(0xFFE2E8F0);
  static const danger = Color(0xFF991B1B);
}

ThemeData buildCoopTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: CoopColors.primary,
    primary: CoopColors.primary,
    secondary: CoopColors.sunshine,
    surface: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: CoopColors.page,
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        color: CoopColors.ink,
        fontSize: 28,
        fontWeight: FontWeight.w700,
        height: 1.2,
      ),
      titleLarge: TextStyle(
        color: CoopColors.ink,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      bodyMedium: TextStyle(color: CoopColors.ink, height: 1.45),
      bodySmall: TextStyle(color: CoopColors.secondaryInk, height: 1.4),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      hintStyle: const TextStyle(color: Color(0xFF85918E), fontSize: 14),
      labelStyle: const TextStyle(
        color: CoopColors.primary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: Color(0xFFC7D1CF)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: Color(0xFFC7D1CF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: CoopColors.primary, width: 1.7),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: CoopColors.danger),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: CoopColors.primary,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: .12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
  );
}
