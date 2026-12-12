import 'package:flutter/material.dart';
import '../models/user_presence.dart';

/// BBBL Matte Obsidian & Electric Royal Blue / Cyan design system.
/// Uses 100% locally bundled fonts (Inter, Vazirmatn, JetBrainsMono).
class BbblColors {
  BbblColors._();

  static const Color bg = Color(0xFF07090E);
  static const Color surface = Color(0xFF0E1118);
  static const Color surfaceElevated = Color(0xFF141925);
  static const Color surfaceHover = Color(0xFF1A2131);
  static const Color border = Color(0xFF21293B);
  static const Color borderSubtle = Color(0xFF181E2D);

  static const Color primary = Color(0xFF2563EB);
  static const Color primaryBright = Color(0xFF3B82F6);
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentSoft = Color(0x1F2563EB);

  static const Color textPrimary = Color(0xFFF3F6FC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);

  static const Color online = Color(0xFF22C55E);
  static const Color gaming = Color(0xFF38BDF8);
  static const Color idle = Color(0xFFF59E0B);
  static const Color afk = Color(0xFFF97316);
  static const Color busy = Color(0xFFEF4444);
  static const Color out = Color(0xFFA855F7);
  static const Color offline = Color(0xFF64748B);

  static const Color danger = Color(0xFFEF4444);
  static const Color warning = Color(0xFFF59E0B);
  static const Color success = Color(0xFF22C55E);

  static Color forStatus(PresenceStatus status) {
    switch (status) {
      case PresenceStatus.online:
        return online;
      case PresenceStatus.gaming:
        return gaming;
      case PresenceStatus.idle:
        return idle;
      case PresenceStatus.afk:
        return afk;
      case PresenceStatus.busy:
        return busy;
      case PresenceStatus.out:
        return out;
      case PresenceStatus.offline:
        return offline;
    }
  }
}

class BbblTheme {
  BbblTheme._();

  static const String fontSans = 'Inter';
  static const String fontPersian = 'Vazirmatn';
  static const String fontMono = 'JetBrainsMono';

  static const List<String> fontFallback = <String>[
    fontPersian,
    fontSans,
  ];

  static TextStyle monoStyle({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color color = BbblColors.textSecondary,
  }) {
    return TextStyle(
      fontFamily: fontMono,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
    );
  }

  static ThemeData build() {
    const colorScheme = ColorScheme.dark(
      brightness: Brightness.dark,
      primary: BbblColors.primary,
      onPrimary: Colors.white,
      secondary: BbblColors.accentCyan,
      onSecondary: BbblColors.bg,
      surface: BbblColors.surface,
      onSurface: BbblColors.textPrimary,
      error: BbblColors.danger,
      onError: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: BbblColors.bg,
      fontFamily: fontSans,
      fontFamilyFallback: fontFallback,
      dividerColor: BbblColors.border,
      cardColor: BbblColors.surface,
      dialogTheme: DialogThemeData(
        backgroundColor: BbblColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BbblColors.bg,
        hintStyle: const TextStyle(color: BbblColors.textMuted, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: BbblColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: BbblColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: BbblColors.primaryBright, width: 1.4),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: BbblColors.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(
            fontFamily: fontSans,
            fontFamilyFallback: fontFallback,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: BbblColors.textPrimary,
          side: const BorderSide(color: BbblColors.border),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(
            fontFamily: fontSans,
            fontFamilyFallback: fontFallback,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(BbblColors.border),
        radius: const Radius.circular(6),
        thickness: WidgetStateProperty.all(6),
      ),
    );
  }
}
