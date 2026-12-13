import 'package:flutter/material.dart';
import '../models/user_presence.dart';

/// BBBL Pure Monochrome Black & White design system.
/// Zero gradients, zero splash latency, 100% locally bundled fonts (Geist, Vazirmatn, GeistMono).
class BbblColors {
  BbblColors._();

  static const Color bg = Color(0xFF08080A);
  static const Color surface = Color(0xFF0F0F12);
  static const Color surfaceElevated = Color(0xFF16161B);
  static const Color surfaceHover = Color(0xFF202026);
  static const Color surfaceBright = Color(0xFF2C2C34);
  static const Color border = Color(0xFF27272E);
  static const Color borderSubtle = Color(0xFF1B1B21);
  static const Color borderActive = Color(0xFFFFFFFF);

  static const Color primary = Color(0xFFFFFFFF);
  static const Color primaryBright = Color(0xFFE4E4E7);
  static const Color primaryContainer = Color(0xFF222228);
  static const Color accentCyan = Color(0xFFFFFFFF);
  static const Color accentSoft = Color(0x1EFFFFFF);

  static const Color textPrimary = Color(0xFFFAFAFA);
  static const Color textSecondary = Color(0xFFA1A1AA);
  static const Color textMuted = Color(0xFF71717A);

  static const Color online = Color(0xFF22C55E);
  static const Color gaming = Color(0xFFE4E4E7);
  static const Color idle = Color(0xFFF59E0B);
  static const Color afk = Color(0xFFD4D4D8);
  static const Color busy = Color(0xFFEF4444);
  static const Color out = Color(0xFFA1A1AA);
  static const Color offline = Color(0xFF52525B);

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

/// Fast, minimal fade modal helper (110ms) for snappy desktop responsiveness.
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
    barrierColor: Colors.black.withValues(alpha: 0.72),
    transitionDuration: const Duration(milliseconds: 110),
    pageBuilder: (ctx, anim, secondaryAnim) => builder(ctx),
    transitionBuilder: (ctx, anim, secondaryAnim, child) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: child,
      );
    },
  );
}

class BbblTheme {
  BbblTheme._();

  static const String fontSans = 'Geist';
  static const String fontPersian = 'Vazirmatn';
  static const String fontMono = 'GeistMono';
  static const String fontEmoji = 'AppleColorEmoji';

  static const List<String> fontFallback = <String>[
    fontPersian,
    fontSans,
    fontEmoji,
    'Segoe UI Emoji',
    'Segoe UI Symbol',
  ];

  static TextStyle monoStyle({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color color = BbblColors.textSecondary,
  }) {
    return TextStyle(
      fontFamily: fontMono,
      fontFamilyFallback: fontFallback,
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
      onPrimary: BbblColors.bg,
      primaryContainer: BbblColors.primaryContainer,
      onPrimaryContainer: BbblColors.textPrimary,
      secondary: BbblColors.primaryBright,
      onSecondary: BbblColors.bg,
      secondaryContainer: BbblColors.primaryContainer,
      onSecondaryContainer: BbblColors.textPrimary,
      tertiary: BbblColors.textSecondary,
      onTertiary: BbblColors.bg,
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
      displayLarge: baseText.copyWith(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -0.6),
      displayMedium: baseText.copyWith(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.45),
      displaySmall: baseText.copyWith(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.35),
      headlineMedium: baseText.copyWith(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.25),
      headlineSmall: baseText.copyWith(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -0.2),
      titleLarge: baseText.copyWith(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.2),
      titleMedium: baseText.copyWith(fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: -0.1),
      titleSmall: baseText.copyWith(fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: -0.1),
      bodyLarge: baseText.copyWith(fontSize: 14, fontWeight: FontWeight.w400, height: 1.42),
      bodyMedium: baseText.copyWith(fontSize: 13, fontWeight: FontWeight.w400, height: 1.4),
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
      splashFactory: NoSplash.splashFactory,
      iconTheme: const IconThemeData(color: BbblColors.textPrimary, size: 18),
      dividerColor: BbblColors.border,
      dividerTheme: const DividerThemeData(
        color: BbblColors.border,
        thickness: 1,
        space: 1,
      ),
      cardColor: BbblColors.surface,
      hoverColor: Colors.white.withValues(alpha: 0.06),
      highlightColor: Colors.white.withValues(alpha: 0.10),
      splashColor: Colors.transparent,
      focusColor: Colors.white.withValues(alpha: 0.12),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: Colors.white,
        selectionColor: Colors.white.withValues(alpha: 0.24),
        selectionHandleColor: Colors.white,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BbblColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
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
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: BbblColors.surfaceElevated,
        selectedColor: Colors.white,
        disabledColor: BbblColors.surface,
        checkmarkColor: BbblColors.bg,
        deleteIconColor: BbblColors.textSecondary,
        labelStyle: baseText.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: BbblColors.textPrimary,
        ),
        secondaryLabelStyle: baseText.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: BbblColors.bg,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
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
          color: BbblColors.textPrimary,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
        helperStyle: baseText.copyWith(color: BbblColors.textMuted, fontSize: 11.5),
        errorStyle: baseText.copyWith(color: BbblColors.danger, fontSize: 11.5),
        contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: BbblColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: BbblColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Colors.white, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: BbblColors.danger),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: BbblColors.bg,
          disabledBackgroundColor: BbblColors.surfaceElevated,
          disabledForegroundColor: BbblColors.textMuted,
          elevation: 0,
          splashFactory: NoSplash.splashFactory,
          animationDuration: Duration.zero,
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          textStyle: const TextStyle(
            fontFamily: fontSans,
            fontFamilyFallback: fontFallback,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: BbblColors.bg,
          disabledBackgroundColor: BbblColors.surfaceElevated,
          disabledForegroundColor: BbblColors.textMuted,
          splashFactory: NoSplash.splashFactory,
          animationDuration: Duration.zero,
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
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
          backgroundColor: BbblColors.surfaceElevated,
          disabledForegroundColor: BbblColors.textMuted,
          side: const BorderSide(color: BbblColors.border),
          splashFactory: NoSplash.splashFactory,
          animationDuration: Duration.zero,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          textStyle: const TextStyle(
            fontFamily: fontSans,
            fontFamilyFallback: fontFallback,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: BbblColors.textSecondary,
          disabledForegroundColor: BbblColors.textMuted,
          splashFactory: NoSplash.splashFactory,
          animationDuration: Duration.zero,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(
            fontFamily: fontSans,
            fontFamilyFallback: fontFallback,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: BbblColors.textPrimary,
          hoverColor: BbblColors.surfaceHover,
          highlightColor: Colors.white.withValues(alpha: 0.12),
          splashFactory: NoSplash.splashFactory,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return BbblColors.bg;
          return BbblColors.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return BbblColors.surfaceElevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return BbblColors.border;
        }),
        trackOutlineWidth: WidgetStateProperty.all(1.1),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return BbblColors.surfaceElevated;
        }),
        checkColor: WidgetStateProperty.all(BbblColors.bg),
        side: const BorderSide(color: BbblColors.border, width: 1.3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return BbblColors.textMuted;
        }),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: BbblColors.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        textStyle: baseText.copyWith(fontSize: 13, color: BbblColors.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: BbblColors.surfaceHover,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: BbblColors.border),
        ),
        textStyle: baseText.copyWith(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: BbblColors.textPrimary,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        waitDuration: const Duration(milliseconds: 400),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: Colors.white,
        labelColor: BbblColors.textPrimary,
        unselectedLabelColor: BbblColors.textMuted,
        dividerColor: BbblColors.border,
        overlayColor: WidgetStateProperty.all(Colors.white.withValues(alpha: 0.06)),
        labelStyle: baseText.copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
        unselectedLabelStyle: baseText.copyWith(fontSize: 12.5, fontWeight: FontWeight.w500),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: BbblColors.surface,
        dialBackgroundColor: BbblColors.bg,
        dialHandColor: Colors.white,
        dialTextColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? BbblColors.bg : BbblColors.textPrimary),
        hourMinuteColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : BbblColors.surfaceElevated),
        hourMinuteTextColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? BbblColors.bg : BbblColors.textPrimary),
        dayPeriodColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : BbblColors.surfaceElevated),
        dayPeriodTextColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? BbblColors.bg : BbblColors.textSecondary),
        dayPeriodBorderSide: const BorderSide(color: BbblColors.border),
        entryModeIconColor: Colors.white,
        helpTextStyle: baseText.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: BbblColors.textSecondary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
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
          if (states.contains(WidgetState.selected)) return BbblColors.bg;
          return BbblColors.textPrimary;
        }),
        dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return Colors.transparent;
        }),
        todayForegroundColor: WidgetStateProperty.all(Colors.white),
        todayBorder: const BorderSide(color: Colors.white),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: BbblColors.border),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: Colors.white,
        linearTrackColor: BbblColors.surfaceElevated,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) || states.contains(WidgetState.dragged)) {
            return Colors.white.withValues(alpha: 0.45);
          }
          return BbblColors.border;
        }),
        radius: const Radius.circular(6),
        thickness: WidgetStateProperty.all(6),
      ),
    );
  }
}
