import 'package:flutter/material.dart';

class AppTheme {
  static const Color bg = Color(0xFFF4F5FA);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceAlt = Color(0xFFF1F3F8);
  static const Color border = Color(0xFFE8EBF3);
  static const Color accentPink = Color(0xFFFF4B6E);
  static const Color accentOrange = Color(0xFFFF8A3D);
  static const Color teal = Color(0xFF00BFA5);
  static const Color darkPill = Color(0xFF141923);
  static const Color textPrimary = Color(0xFF1C2230);
  static const Color textSecondary = Color(0xFF6B7385);

  static const LinearGradient brandGradient = LinearGradient(
    colors: [accentPink, accentOrange],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  static List<BoxShadow> softShadow = [
    BoxShadow(
      color: const Color(0xFF1A2238).withValues(alpha: 0.06),
      blurRadius: 18,
      offset: const Offset(0, 6),
    ),
  ];

  static ThemeData lightTheme() {
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.light(
        primary: accentPink,
        secondary: accentOrange,
        surface: surface,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: textPrimary,
      ),
      textTheme: base.textTheme.apply(
        fontFamily: 'Inter',
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceAlt,
        hintStyle: const TextStyle(color: textSecondary, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: accentPink, width: 1.5),
        ),
      ),
    );
  }
}
