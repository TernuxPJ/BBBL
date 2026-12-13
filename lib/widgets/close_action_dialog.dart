import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme/bbbl_theme.dart';
import 'bbbl_icon.dart';

enum CloseDialogChoice {
  minimizeToTray,
  quitApp,
  cancel,
}

class CloseDialogResult {
  const CloseDialogResult({
    required this.choice,
    this.rememberChoice = false,
  });

  final CloseDialogChoice choice;
  final bool rememberChoice;
}

/// Modern flat monochrome Black & White Close Action Dialog with Geist + Vazirmatn
/// typography, inline SVG icons, "Remember my choice" persistence, and Esc/Enter shortcuts.
Future<CloseDialogResult?> showBbblCloseDialog(BuildContext context) {
  return showGeneralDialog<CloseDialogResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close BBBL',
    barrierColor: const Color(0xBA000000),
    transitionDuration: const Duration(milliseconds: 170),
    pageBuilder: (ctx, anim, secondaryAnim) => const _CloseActionDialogBody(),
    transitionBuilder: (ctx, anim, secondaryAnim, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _CloseActionDialogBody extends StatefulWidget {
  const _CloseActionDialogBody();

  @override
  State<_CloseActionDialogBody> createState() => _CloseActionDialogBodyState();
}

class _CloseActionDialogBodyState extends State<_CloseActionDialogBody> {
  bool _rememberChoice = false;
  CloseDialogChoice _selected = CloseDialogChoice.minimizeToTray;

  void _confirm(CloseDialogChoice choice) {
    Navigator.of(context).pop(
      CloseDialogResult(
        choice: choice,
        rememberChoice:
            choice != CloseDialogChoice.cancel && _rememberChoice,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _confirm(CloseDialogChoice.cancel),
        const SingleActivator(LogicalKeyboardKey.enter): () =>
            _confirm(_selected),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => setState(
              () => _selected = CloseDialogChoice.quitApp,
            ),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => setState(
              () => _selected = CloseDialogChoice.minimizeToTray,
            ),
      },
      child: Focus(
        autofocus: true,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: 424,
              decoration: BoxDecoration(
                color: BbblColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: BbblColors.border),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 16, 14),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: BbblColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: BbblColors.border),
                          ),
                          padding: const EdgeInsets.all(5),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(5),
                            child: Image.asset(
                              'assets/branding/bbbl_logo.png',
                              width: 24,
                              height: 24,
                              cacheWidth: 48,
                              cacheHeight: 48,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Close BBBL',
                                style: TextStyle(
                                  fontFamily: BbblTheme.fontSans,
                                  fontFamilyFallback: BbblTheme.fontFallback,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: BbblColors.textPrimary,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Choose what happens when you close the window',
                                style: TextStyle(
                                  fontFamily: BbblTheme.fontSans,
                                  fontFamilyFallback: BbblTheme.fontFallback,
                                  fontSize: 12,
                                  color: BbblColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        InkWell(
                          onTap: () => _confirm(CloseDialogChoice.cancel),
                          borderRadius: BorderRadius.circular(8),
                          splashFactory: NoSplash.splashFactory,
                          child: Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: BbblColors.surfaceElevated,
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: BbblColors.borderSubtle),
                            ),
                            child: const BbblIcon(
                              'close',
                              size: 13,
                              color: BbblColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Divider(height: 1, color: BbblColors.borderSubtle),

                  // Action Options
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _CloseOptionCard(
                          iconName: 'tray',
                          title: 'Minimize to Tray',
                          subtitle:
                              'Stay online in the background and receive notifications',
                          badgeText: 'RECOMMENDED',
                          isPrimary: true,
                          isSelected:
                              _selected == CloseDialogChoice.minimizeToTray,
                          onHover: () => setState(
                            () => _selected = CloseDialogChoice.minimizeToTray,
                          ),
                          onTap: () =>
                              _confirm(CloseDialogChoice.minimizeToTray),
                        ),
                        const SizedBox(height: 9),
                        _CloseOptionCard(
                          iconName: 'power',
                          title: 'Quit BBBL',
                          subtitle:
                              'Disconnect from your room and exit completely',
                          isDanger: true,
                          isSelected: _selected == CloseDialogChoice.quitApp,
                          onHover: () => setState(
                            () => _selected = CloseDialogChoice.quitApp,
                          ),
                          onTap: () => _confirm(CloseDialogChoice.quitApp),
                        ),
                        const SizedBox(height: 12),

                        // Remember my choice toggle
                        InkWell(
                          onTap: () => setState(
                            () => _rememberChoice = !_rememberChoice,
                          ),
                          borderRadius: BorderRadius.circular(8),
                          splashFactory: NoSplash.splashFactory,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 4,
                            ),
                            child: Row(
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 120),
                                  width: 17,
                                  height: 17,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _rememberChoice
                                        ? Colors.white
                                        : BbblColors.surfaceElevated,
                                    borderRadius: BorderRadius.circular(4.5),
                                    border: Border.all(
                                      color: _rememberChoice
                                          ? Colors.white
                                          : BbblColors.border,
                                    ),
                                  ),
                                  child: _rememberChoice
                                      ? const BbblIcon(
                                          'check',
                                          size: 11,
                                          color: BbblColors.bg,
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 9),
                                const Text(
                                  'Remember my choice',
                                  style: TextStyle(
                                    fontFamily: BbblTheme.fontSans,
                                    fontFamilyFallback: BbblTheme.fontFallback,
                                    fontSize: 12.2,
                                    fontWeight: FontWeight.w500,
                                    color: BbblColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Divider(height: 1, color: BbblColors.borderSubtle),

                  // Footer
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Row(
                      children: [
                        _KeyHintChip(label: 'ESC'),
                        const SizedBox(width: 6),
                        const Text(
                          'Cancel',
                          style: TextStyle(
                            fontFamily: BbblTheme.fontSans,
                            fontFamilyFallback: BbblTheme.fontFallback,
                            fontSize: 11.5,
                            color: BbblColors.textMuted,
                          ),
                        ),
                        const SizedBox(width: 12),
                        _KeyHintChip(label: 'ENTER'),
                        const SizedBox(width: 6),
                        const Text(
                          'Confirm',
                          style: TextStyle(
                            fontFamily: BbblTheme.fontSans,
                            fontFamilyFallback: BbblTheme.fontFallback,
                            fontSize: 11.5,
                            color: BbblColors.textMuted,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => _confirm(CloseDialogChoice.cancel),
                          style: TextButton.styleFrom(
                            foregroundColor: BbblColors.textPrimary,
                            backgroundColor: BbblColors.surfaceElevated,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: BbblColors.border),
                            ),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              fontFamily: BbblTheme.fontSans,
                              fontFamilyFallback: BbblTheme.fontFallback,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyHintChip extends StatelessWidget {
  const _KeyHintChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: BbblColors.surfaceElevated,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: BbblColors.border),
      ),
      child: Text(
        label,
        style: BbblTheme.monoStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: BbblColors.textMuted,
        ),
      ),
    );
  }
}

class _CloseOptionCard extends StatefulWidget {
  const _CloseOptionCard({
    required this.iconName,
    required this.title,
    required this.subtitle,
    required this.onTap,
    required this.onHover,
    this.badgeText,
    this.isPrimary = false,
    this.isDanger = false,
    this.isSelected = false,
  });

  final String iconName;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback onHover;
  final String? badgeText;
  final bool isPrimary;
  final bool isDanger;
  final bool isSelected;

  @override
  State<_CloseOptionCard> createState() => _CloseOptionCardState();
}

class _CloseOptionCardState extends State<_CloseOptionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = _hovered || widget.isSelected;
    final bgColor = active
        ? (widget.isDanger ? const Color(0xFF1F1215) : BbblColors.surfaceHover)
        : BbblColors.surfaceElevated;
    final borderColor = active
        ? (widget.isDanger ? BbblColors.danger : Colors.white)
        : BbblColors.border;
    final iconBg = widget.isDanger
        ? (active ? BbblColors.danger : const Color(0x26EF4444))
        : (widget.isPrimary ? Colors.white : BbblColors.surface);
    final iconColor = widget.isDanger
        ? (active ? Colors.white : BbblColors.danger)
        : (widget.isPrimary ? BbblColors.bg : Colors.white);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHover();
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: BbblIcon(widget.iconName, size: 17, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.title,
                            style: TextStyle(
                              fontFamily: BbblTheme.fontSans,
                              fontFamilyFallback: BbblTheme.fontFallback,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: widget.isDanger && active
                                  ? const Color(0xFFFCA5A5)
                                  : BbblColors.textPrimary,
                            ),
                          ),
                        ),
                        if (widget.badgeText != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Text(
                              widget.badgeText!,
                              style: BbblTheme.monoStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: const TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontFamilyFallback: BbblTheme.fontFallback,
                        fontSize: 11.8,
                        color: BbblColors.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              BbblIcon(
                'chevron_right',
                size: 14,
                color: active ? Colors.white : BbblColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
