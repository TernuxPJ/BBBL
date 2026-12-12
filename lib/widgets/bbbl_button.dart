import 'package:flutter/material.dart';
import '../core/theme/bbbl_theme.dart';
import 'bbbl_icon.dart';

/// Instant-response monochrome desktop action button (zero gesture delay, zero bounce).
class BbblAnimatedButton extends StatefulWidget {
  const BbblAnimatedButton({
    super.key,
    required this.onTap,
    required this.label,
    this.iconName,
    this.accentColor = BbblColors.primary,
    this.isPrimary = true,
    this.isPulsing = false,
    this.compact = false,
  });

  final VoidCallback? onTap;
  final String label;
  final String? iconName;
  final Color accentColor;
  final bool isPrimary;
  final bool isPulsing;
  final bool compact;

  @override
  State<BbblAnimatedButton> createState() => _BbblAnimatedButtonState();
}

class _BbblAnimatedButtonState extends State<BbblAnimatedButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null;
    final isLightAccent = widget.accentColor.computeLuminance() > 0.5;
    final primaryFg = isLightAccent ? BbblColors.bg : Colors.white;

    final bg = disabled
        ? BbblColors.surfaceElevated
        : (widget.isPrimary
            ? (_hovered ? widget.accentColor.withValues(alpha: 0.88) : widget.accentColor)
            : (_hovered ? BbblColors.surfaceHover : BbblColors.surfaceElevated));

    final borderColor = disabled
        ? BbblColors.borderSubtle
        : (widget.isPrimary
            ? widget.accentColor
            : (_hovered ? Colors.white.withValues(alpha: 0.35) : BbblColors.border));

    final fg = disabled
        ? BbblColors.textMuted
        : (widget.isPrimary ? primaryFg : BbblColors.textPrimary);

    return MouseRegion(
      cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: borderColor),
        ),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(9),
          splashFactory: NoSplash.splashFactory,
          overlayColor: WidgetStateProperty.all(Colors.transparent),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 12 : 15,
              vertical: widget.compact ? 8 : 10,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.iconName != null) ...[
                  BbblIcon(
                    widget.iconName!,
                    size: widget.compact ? 14 : 15.5,
                    color: fg,
                  ),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: BbblTheme.fontSans,
                      fontFamilyFallback: BbblTheme.fontFallback,
                      fontSize: widget.compact ? 12 : 12.8,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Instant-response square icon action button.
class BbblIconAction extends StatefulWidget {
  const BbblIconAction({
    super.key,
    required this.iconName,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.activeColor = BbblColors.danger,
    this.iconColor = BbblColors.textSecondary,
    this.size = 36,
  });

  final String iconName;
  final String tooltip;
  final VoidCallback? onTap;
  final bool active;
  final Color activeColor;
  final Color iconColor;
  final double size;

  @override
  State<BbblIconAction> createState() => _BbblIconActionState();
}

class _BbblIconActionState extends State<BbblIconAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null;
    final isLightActive = widget.activeColor.computeLuminance() > 0.5;
    final bg = disabled
        ? BbblColors.bg
        : (widget.active
            ? widget.activeColor
            : (_hovered ? BbblColors.surfaceHover : BbblColors.surfaceElevated));
    final border = disabled
        ? BbblColors.borderSubtle
        : (widget.active
            ? widget.activeColor
            : (_hovered ? Colors.white.withValues(alpha: 0.35) : BbblColors.borderSubtle));
    final fg = disabled
        ? BbblColors.textMuted
        : (widget.active
            ? (isLightActive ? BbblColors.bg : Colors.white)
            : (_hovered ? Colors.white : widget.iconColor));

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: BorderSide(color: border),
          ),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(9),
            splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStateProperty.all(Colors.transparent),
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: Center(
                child: BbblIcon(
                  widget.iconName,
                  size: 16.5,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
