import 'package:flutter/material.dart';
import '../core/theme/bbbl_theme.dart';
import 'bbbl_icon.dart';

enum CloseDialogChoice {
  minimizeToTray,
  quitApp,
  cancel,
}

/// OryvexVPN-inspired 3-item Close Action Dialog with smooth scale+fade in/out transition.
Future<CloseDialogChoice?> showBbblCloseDialog(BuildContext context) {
  return showGeneralDialog<CloseDialogChoice>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close BBBL',
    barrierColor: const Color(0xB3000000),
    transitionDuration: const Duration(milliseconds: 220),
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
          scale: Tween<double>(begin: 0.93, end: 1.0).animate(curved),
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
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 404,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFF06080D),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: BbblColors.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0xAA000000),
                blurRadius: 32,
                offset: Offset(0, 14),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 12),
                child: Text(
                  'Close BBBL',
                  style: TextStyle(
                    fontFamily: BbblTheme.fontSans,
                    fontFamilyFallback: BbblTheme.fontFallback,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: BbblColors.textPrimary,
                  ),
                ),
              ),
              _CloseOptionCard(
                iconName: 'tray',
                title: 'Keep running in the system tray',
                subtitle: 'Hide this window and leave BBBL running',
                onTap: () => Navigator.of(context).pop(CloseDialogChoice.minimizeToTray),
              ),
              const SizedBox(height: 10),
              _CloseOptionCard(
                iconName: 'power',
                title: 'Quit BBBL',
                subtitle: 'Disconnect from room and close the app',
                onTap: () => Navigator.of(context).pop(CloseDialogChoice.quitApp),
              ),
              const SizedBox(height: 10),
              _CloseOptionCard(
                iconName: 'arrow_left',
                title: 'Cancel',
                subtitle: 'Return to BBBL',
                onTap: () => Navigator.of(context).pop(CloseDialogChoice.cancel),
              ),
            ],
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
  });

  final String iconName;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_CloseOptionCard> createState() => _CloseOptionCardState();
}

class _CloseOptionCardState extends State<_CloseOptionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: _hovered ? const Color(0xFF101624) : const Color(0xFF0A0D14),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? BbblColors.primaryBright.withValues(alpha: 0.65)
                  : BbblColors.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              BbblIcon(widget.iconName, size: 19, color: BbblColors.primaryBright),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontFamilyFallback: BbblTheme.fontFallback,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.subtitle,
                      style: const TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontFamilyFallback: BbblTheme.fontFallback,
                        fontSize: 12.5,
                        color: BbblColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              BbblIcon(
                'chevron_right',
                size: 16,
                color: _hovered ? BbblColors.textPrimary : BbblColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
