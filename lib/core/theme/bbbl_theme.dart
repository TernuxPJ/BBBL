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
  static const Color surfaceBright = Color(0xFF212A3E);
  static const Color border = Color(0xFF232C40);
  static const Color borderSubtle = Color(0xFF192030);
  static const Color borderActive = Color(0xFF3B82F6);

  static const Color primary = Color(0xFF2563EB);
  static const Color primaryBright = Color(0xFF3B82F6);
  static const Color primaryContainer = Color(0xFF17284B);
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentSoft = Color(0x242563EB);

  static const Color textPrimary = Color(0xFFF3F6FC);
  static const Color textSecondary = Color(0xFFA8B6CC);
  static const Color textMuted = Color(0xFF74849E);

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

/// Smooth scale + fade In/Out modal helper used across all BBBL dialogs.
Future<T?> showBbblAnimatedDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String barrierLabel = 'Dialog',
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, anim, secondaryAnim) => builder(ctx),
    transitionBuilder: (ctx, anim, secondaryAnim, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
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
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static ThemeData build() {
    const colorScheme = ColorScheme.dark(
      brightness: Brightness.dark,
      primary: BbblColors.primary,
      onPrimary: Colors.white,
      primaryContainer: BbblColors.primaryContainer,
      onPrimaryContainer: BbblColors.textPrimary,
      secondary: BbblColors.accentCyan,
      onSecondary: Colors.white,
      secondaryContainer: BbblColors.primaryContainer,
      onSecondaryContainer: BbblColors.textPrimary,
      tertiary: BbblColors.primaryBright,
      onTertiary: Colors.white,
      surface: BbblColors.surface,
      onSurface: BbblColors.textPrimary,
      onSurfaceVariant: BbblColors.textSecondary,
      surfaceContainerLowest: BbblColors.bg,
      surfaceContainerLow: BbblColors.surface,
      surfaceContainer: BbblColors.surfaceElevated,
      surfaceContainerHigh: BbblColors.surfaceHover,
      surfaceContainerHighest: BbblColors.surfaceBright,
      outline: BbblColors.border,
      outlineVariant: BbblColors.borderSubtle,
      error: BbblColors.danger,
      onError: Colors.white,
    );

    const baseText = TextStyle(
      fontFamily: fontSans,
      fontFamilyFallback: fontFallback,
      color: BbblColors.textPrimary,
    );

    final textTheme = TextTheme(
      displayLarge: baseText.copyWith(fontSize: 32, fontWeight: FontWeight.w700),
      displayMedium: baseText.copyWith(fontSize: 26, fontWeight: FontWeight.w700),
      displaySmall: baseText.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
      headlineMedium: baseText.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
      headlineSmall: baseText.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
      titleLarge: baseText.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      titleMedium: baseText.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      titleSmall: baseText.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      bodyLarge: baseText.copyWith(fontSize: 14, fontWeight: FontWeight.w400),
      bodyMedium: baseText.copyWith(fontSize: 13, fontWeight: FontWeight.w400),
      bodySmall: baseText.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: BbblColors.textSecondary,
      ),
      labelLarge: baseText.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      labelMedium: baseText.copyWith(fontSize: 12, fontWeight: FontWeight.w500),
      labelSmall: baseText.copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: BbblColors.textSecondary,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: BbblColors.bg,
      canvasColor: BbblColors.surfaceElevated,
      fontFamily: fontSans,
      fontFamilyFallback: fontFallback,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      iconTheme: const IconThemeData(color: BbblColors.textPrimary, size: 18),
      dividerColor: BbblColors.border,
      dividerTheme: const DividerThemeData(
        color: BbblColors.border,
        thickness: 1,
        space: 1,
      ),
      cardColor: BbblColors.surface,
      hoverColor: BbblColors.primary.withValues(alpha: 0.09),
      highlightColor: BbblColors.primary.withValues(alpha: 0.14),
      splashColor: BbblColors.accentCyan.withValues(alpha: 0.10),
      focusColor: BbblColors.primaryBright.withValues(alpha: 0.16),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: BbblColors.accentCyan,
        selectionColor: BbblColors.primary.withValues(alpha: 0.36),
        selectionHandleColor: BbblColors.accentCyan,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BbblColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 18,
        shadowColor: Colors.black.withValues(alpha: 0.65),
        titleTextStyle: baseText.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: BbblColors.textPrimary,
        ),
        contentTextStyle: baseText.copyWith(
          fontSize: 13,
          color: BbblColors.textSecondary,
          height: 1.5,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: BbblColors.surfaceElevated,
        selectedColor: BbblColors.primary.withValues(alpha: 0.28),
        disabledColor: BbblColors.surface,
        checkmarkColor: BbblColors.accentCyan,
        deleteIconColor: BbblColors.textSecondary,
        labelStyle: baseText.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: BbblColors.textPrimary,
        ),
        secondaryLabelStyle: baseText.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: BbblColors.border),
        ),
        side: const BorderSide(color: BbblColors.border),
        elevation: 0,
        pressElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BbblColors.bg,
        hintStyle: baseText.copyWith(color: BbblColors.textMuted, fontSize: 13),
        labelStyle: baseText.copyWith(color: BbblColors.textSecondary, fontSize: 12.5),
        floatingLabelStyle: baseText.copyWith(
          color: BbblColors.accentCyan,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
        helperStyle: baseText.copyWith(color: BbblColors.textMuted, fontSize: 11.5),
        errorStyle: baseText.copyWith(color: BbblColors.danger, fontSize: 11.5),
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
          borderSide: const BorderSide(color: BbblColors.primaryBright, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: BbblColors.danger),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: BbblColors.primary,
          foregroundColor: Colors.white,
          disabledBackgroundColor: BbblColors.surfaceElevated,
          disabledForegroundColor: BbblColors.textMuted,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: baseText.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: BbblColors.primary,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: baseText.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: BbblColors.textPrimary,
          backgroundColor: BbblColors.surfaceElevated.withValues(alpha: 0.55),
          side: const BorderSide(color: BbblColors.border),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: baseText.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: BbblColors.textPrimary,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: BbblColors.textSecondary,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          textStyle: baseText.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: BbblColors.textPrimary,
          hoverColor: BbblColors.surfaceHover,
          highlightColor: BbblColors.primary.withValues(alpha: 0.16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return BbblColors.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return BbblColors.primary;
          return BbblColors.surfaceElevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return BbblColors.primaryBright;
          return BbblColors.border;
        }),
        trackOutlineWidth: WidgetStateProperty.all(1.1),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return BbblColors.primary;
          return BbblColors.surfaceElevated;
        }),
        checkColor: WidgetStateProperty.all(Colors.white),
        side: const BorderSide(color: BbblColors.border, width: 1.3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: BbblColors.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        textStyle: baseText.copyWith(fontSize: 13, color: BbblColors.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: BbblColors.surfaceHover,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: BbblColors.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        textStyle: baseText.copyWith(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: BbblColors.textPrimary,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        waitDuration: const Duration(milliseconds: 350),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: BbblColors.accentCyan,
        labelColor: BbblColors.textPrimary,
        unselectedLabelColor: BbblColors.textMuted,
        dividerColor: BbblColors.border,
        overlayColor: WidgetStateProperty.all(BbblColors.primary.withValues(alpha: 0.08)),
        labelStyle: baseText.copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
        unselectedLabelStyle: baseText.copyWith(fontSize: 12.5, fontWeight: FontWeight.w500),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: BbblColors.surface,
        dialBackgroundColor: BbblColors.bg,
        dialHandColor: BbblColors.primary,
        dialTextColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : BbblColors.textPrimary),
        hourMinuteColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? BbblColors.primary.withValues(alpha: 0.28)
                : BbblColors.surfaceElevated),
        hourMinuteTextColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : BbblColors.textPrimary),
        dayPeriodColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? BbblColors.primary.withValues(alpha: 0.28)
                : BbblColors.surfaceElevated),
        dayPeriodTextColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : BbblColors.textSecondary),
        dayPeriodBorderSide: const BorderSide(color: BbblColors.border),
        entryModeIconColor: BbblColors.accentCyan,
        helpTextStyle: baseText.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: BbblColors.textSecondary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: BbblColors.surface,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: BbblColors.surfaceElevated,
        headerForegroundColor: BbblColors.textPrimary,
        weekdayStyle: baseText.copyWith(fontSize: 12, color: BbblColors.textMuted),
        dayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return BbblColors.textPrimary;
        }),
        dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return BbblColors.primary;
          return Colors.transparent;
        }),
        todayForegroundColor: WidgetStateProperty.all(BbblColors.accentCyan),
        todayBorder: const BorderSide(color: BbblColors.accentCyan),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: BbblColors.accentCyan,
        linearTrackColor: BbblColors.surfaceElevated,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) || states.contains(WidgetState.dragged)) {
            return BbblColors.primaryBright.withValues(alpha: 0.65);
          }
          return BbblColors.border;
        }),
        radius: const Radius.circular(6),
        thickness: WidgetStateProperty.all(6),
      ),
    );
  }
}
