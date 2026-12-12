import 'package:flutter/material.dart';
import '../core/theme/bbbl_theme.dart';
import 'bbbl_icon.dart';

/// Tactile, animated desktop action button with hover glow and smooth press scale.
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

class _BbblAnimatedButtonState extends State<BbblAnimatedButton>
    with SingleTickerProviderStateMixin {
  bool _hovered = false;
  bool _pressed = false;
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.isPulsing) _pulseCtrl.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant BbblAnimatedButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPulsing && !_pulseCtrl.isAnimating) {
      _pulseCtrl.repeat(reverse: true);
    } else if (!widget.isPulsing && _pulseCtrl.isAnimating) {
      _pulseCtrl.stop();
      _pulseCtrl.reset();
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null;
    final baseBg = widget.isPrimary
        ? (_hovered ? widget.accentColor.withValues(alpha: 0.92) : widget.accentColor)
        : (_hovered ? BbblColors.surfaceHover : BbblColors.surfaceElevated);
    final borderColor = widget.isPrimary
        ? widget.accentColor.withValues(alpha: _hovered ? 0.95 : 0.65)
        : (_hovered ? widget.accentColor.withValues(alpha: 0.6) : BbblColors.border);

    return MouseRegion(
      cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTapDown: disabled ? null : (_) => setState(() => _pressed = true),
        onTapUp: disabled
            ? null
            : (_) {
                setState(() => _pressed = false);
                widget.onTap?.call();
              },
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.965 : 1.0,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOutCubic,
          child: AnimatedBuilder(
            animation: _pulseCtrl,
            builder: (ctx, child) {
              final glowAlpha = widget.isPulsing
                  ? 0.22 + (_pulseCtrl.value * 0.35)
                  : (_hovered ? 0.24 : 0.0);
              return AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.symmetric(
                  horizontal: widget.compact ? 11 : 15,
                  vertical: widget.compact ? 8 : 11,
                ),
                decoration: BoxDecoration(
                  color: disabled ? BbblColors.surfaceElevated : baseBg,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: disabled ? BbblColors.borderSubtle : borderColor,
                  ),
                  boxShadow: glowAlpha > 0 && !disabled
                      ? [
                          BoxShadow(
                            color: widget.accentColor.withValues(alpha: glowAlpha),
                            blurRadius: widget.isPulsing ? 18 : 14,
                            spreadRadius: widget.isPulsing ? 1 : 0,
                          ),
                        ]
                      : null,
                ),
                child: child,
              );
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.iconName != null) ...[
                  BbblIcon(
                    widget.iconName!,
                    size: widget.compact ? 14.5 : 16,
                    color: disabled
                        ? BbblColors.textMuted
                        : (widget.isPrimary ? Colors.white : BbblColors.accentCyan),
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
                      fontSize: widget.compact ? 12 : 12.8,
                      fontWeight: FontWeight.w600,
                      color: disabled
                          ? BbblColors.textMuted
                          : (widget.isPrimary ? Colors.white : BbblColors.textPrimary),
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

/// Compact square animated icon button with hover highlight, glow & press scale.
class BbblIconAction extends StatefulWidget {
  const BbblIconAction({
    super.key,
    required this.iconName,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.activeColor = BbblColors.danger,
    this.iconColor = BbblColors.textSecondary,
    this.size = 38,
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
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null;
    final bg = widget.active
        ? widget.activeColor
        : (_hovered ? BbblColors.surfaceHover : BbblColors.surfaceElevated);
    final border = widget.active
        ? widget.activeColor
        : (_hovered ? BbblColors.primaryBright.withValues(alpha: 0.55) : BbblColors.borderSubtle);

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          onTapDown: disabled ? null : (_) => setState(() => _pressed = true),
          onTapUp: disabled
              ? null
              : (_) {
                  setState(() => _pressed = false);
                  widget.onTap?.call();
                },
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? 0.91 : 1.0,
            duration: const Duration(milliseconds: 100),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              width: widget.size,
              height: widget.size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: disabled ? BbblColors.bg : bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: disabled ? BbblColors.borderSubtle : border),
                boxShadow: widget.active
                    ? [
                        BoxShadow(
                          color: widget.activeColor.withValues(alpha: 0.38),
                          blurRadius: 14,
                        ),
                      ]
                    : null,
              ),
              child: BbblIcon(
                widget.iconName,
                size: 17,
                color: disabled
                    ? BbblColors.textMuted
                    : (widget.active ? Colors.white : (_hovered ? BbblColors.accentCyan : widget.iconColor)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
