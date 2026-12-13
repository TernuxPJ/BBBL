import 'package:flutter/material.dart';
import '../theme/bbbl_theme.dart';

/// Utilities for bilingual English (LTR) + Persian/Farsi (RTL) rendering.
class TextDirectionHelper {
  TextDirectionHelper._();

  static final RegExp _rtlCharRegex = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
  );
  static final RegExp _ltrCharRegex = RegExp(r'[A-Za-z]');

  /// Returns true if the text contains Persian/Arabic RTL characters.
  static bool containsRtl(String text) => _rtlCharRegex.hasMatch(text);

  /// Determines natural TextDirection from the first strong directional character.
  static TextDirection detectDirection(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return TextDirection.ltr;

    for (final rune in trimmed.runes) {
      final ch = String.fromCharCode(rune);
      if (_rtlCharRegex.hasMatch(ch)) return TextDirection.rtl;
      if (_ltrCharRegex.hasMatch(ch)) return TextDirection.ltr;
    }
    return TextDirection.ltr;
  }

  /// Picks Vazirmatn for Persian/RTL strings and Geist for Latin strings.
  static String fontFamilyFor(String text) {
    return containsRtl(text) ? BbblTheme.fontPersian : BbblTheme.fontSans;
  }

  /// Convenience TextStyle that automatically switches font family for EN/FA.
  static TextStyle adaptiveStyle(
    String text, {
    double fontSize = 13.5,
    FontWeight fontWeight = FontWeight.w400,
    Color color = BbblColors.textPrimary,
    double height = 1.45,
  }) {
    return TextStyle(
      fontFamily: fontFamilyFor(text),
      fontFamilyFallback: BbblTheme.fontFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
    );
  }
}
