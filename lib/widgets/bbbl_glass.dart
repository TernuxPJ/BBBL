import 'package:flutter/material.dart';
import '../core/theme/bbbl_theme.dart';

/// Clean flat monochrome desktop canvas (zero gradients, zero blur).
class BbblAmbientCanvas extends StatelessWidget {
  const BbblAmbientCanvas({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: BbblColors.bg,
      child: child,
    );
  }
}

/// Crisp flat monochrome desktop card with instant hover border.
class BbblGlassCard extends StatefulWidget {
  const BbblGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = 10,
    this.blurSigma = 0,
    this.tintColor,
    this.accentBorderColor,
    this.interactive = false,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double blurSigma;
  final Color? tintColor;
  final Color? accentBorderColor;
  final bool interactive;
  final VoidCallback? onTap;

  @override
  State<BbblGlassCard> createState() => _BbblGlassCardState();
}

class _BbblGlassCardState extends State<BbblGlassCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.tintColor ?? BbblColors.surface;
    final border = widget.accentBorderColor ??
        (_hovered ? Colors.white.withValues(alpha: 0.25) : BbblColors.borderSubtle);

    Widget content = Container(
      padding: widget.padding,
      decoration: BoxDecoration(
        color: _hovered && widget.interactive ? BbblColors.surfaceElevated : bg,
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(color: border),
      ),
      child: widget.child,
    );

    if (widget.onTap != null) {
      content = Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          splashFactory: NoSplash.splashFactory,
          child: content,
        ),
      );
    }

    if (!widget.interactive && widget.onTap == null) return content;

    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: content,
    );
  }
}
