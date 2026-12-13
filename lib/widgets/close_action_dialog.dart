import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme/bbbl_theme.dart';
import 'bbbl_icon.dart';

enum CloseDialogChoice {
  minimizeToTray,
  quitApp,
  cancel,
}

/// Modern flat monochrome Black & White Close Action Dialog with Geist typography.
Future<CloseDialogChoice?> showBbblCloseDialog(BuildContext context) {
  return showGeneralDialog<CloseDialogChoice>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close BBBL',
    barrierColor: const Color(0xBA000000),
    transitionDuration: const Duration(milliseconds: 180),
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
          scale: Tween<double>(begin: 0.95, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _CloseActionDialogBody extends StatelessWidget {
  const _CloseActionDialogBody();

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(CloseDialogChoice.cancel),
      },
      child: Focus(
        autofocus: true,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: 420,
              decoration: BoxDecoration(
                color: BbblColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: BbblColors.border),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0xCC000000),
                    blurRadius: 36,
                    offset: Offset(0, 16),
                  ),
                ],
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
                                  fontSize: 15.5,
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
                          onTap: () => Navigator.of(context).pop(CloseDialogChoice.cancel),
                          borderRadius: BorderRadius.circular(8),
                          splashFactory: NoSplash.splashFactory,
                          child: Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: BbblColors.surfaceElevated,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: BbblColors.borderSubtle),
                            ),
                            child: const BbblIcon(
                              'close',
                              size: 14,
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
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _CloseOptionCard(
                          iconName: 'tray',
                          title: 'Minimize to System Tray',
                          subtitle: 'Stay online in the background and receive notifications',
                          badgeText: 'RECOMMENDED',
                          isPrimary: true,
                          onTap: () => Navigator.of(context).pop(CloseDialogChoice.minimizeToTray),
                        ),
                        const SizedBox(height: 10),
                        _CloseOptionCard(
                          iconName: 'power',
                          title: 'Quit BBBL',
                          subtitle: 'Disconnect from your room and exit completely',
                          isDanger: true,
                          onTap: () => Navigator.of(context).pop(CloseDialogChoice.quitApp),
                        ),
                      ],
                    ),
                  ),

                  const Divider(height: 1, color: BbblColors.borderSubtle),

                  // Footer
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 16, 12),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: BbblColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: BbblColors.border),
                          ),
                          child: Text(
                            'ESC',
                            style: BbblTheme.monoStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: BbblColors.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        const Text(
                          'to stay in BBBL',
                          style: TextStyle(
                            fontFamily: BbblTheme.fontSans,
                            fontFamilyFallback: BbblTheme.fontFallback,
                            fontSize: 11.5,
                            color: BbblColors.textMuted,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(CloseDialogChoice.cancel),
                          style: TextButton.styleFrom(
                            foregroundColor: BbblColors.textPrimary,
                            backgroundColor: BbblColors.surfaceElevated,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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

class _CloseOptionCard extends StatefulWidget {
  const _CloseOptionCard({
    required this.iconName,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badgeText,
    this.isPrimary = false,
    this.isDanger = false,
  });

  final String iconName;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badgeText;
  final bool isPrimary;
  final bool isDanger;

  @override
  State<_CloseOptionCard> createState() => _CloseOptionCardState();
}

class _CloseOptionCardState extends State<_CloseOptionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _hovered
        ? (widget.isDanger ? const Color(0xFF1F1215) : BbblColors.surfaceHover)
        : BbblColors.surfaceElevated;
    final borderColor = _hovered
        ? (widget.isDanger ? BbblColors.danger : Colors.white)
        : BbblColors.border;
    final iconBg = widget.isDanger
        ? (_hovered ? BbblColors.danger : const Color(0x26EF4444))
        : (widget.isPrimary ? Colors.white : BbblColors.surface);
    final iconColor = widget.isDanger
        ? (_hovered ? Colors.white : BbblColors.danger)
        : (widget.isPrimary ? BbblColors.bg : Colors.white);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: BbblIcon(widget.iconName, size: 18, color: iconColor),
              ),
              const SizedBox(width: 13),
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
                              color: widget.isDanger && _hovered
                                  ? const Color(0xFFFCA5A5)
                                  : BbblColors.textPrimary,
                            ),
                          ),
                        ),
                        if (widget.badgeText != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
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
                    const SizedBox(height: 3),
                    Text(
                      widget.subtitle,
                      style: const TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontFamilyFallback: BbblTheme.fontFallback,
                        fontSize: 12,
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
                size: 15,
                color: _hovered ? Colors.white : BbblColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
