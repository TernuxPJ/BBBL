import 'dart:ui';
import 'package:flutter/material.dart';

/// Tier 1 — Solid Matte Obsidian Base Canvas (zero gradients).
class BbblAmbientCanvas extends StatelessWidget {
  const BbblAmbientCanvas({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF060910),
      child: child,
    );
  }
}

/// Tier 2 & Tier 3 — Apple-inspired Solid Frosted Glass Card tailored to BBBL's
/// Matte Obsidian & Electric Royal Blue / Cyan dark theme (zero gradients).
/// Uses clean solid/translucent fills, crisp 1px outer hairline, subtle top
/// specular highlight line, optional hover lift, and optional BackdropFilter blur.
class BbblGlassCard extends StatefulWidget {
  const BbblGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = 15,
    this.blurSigma = 16,
    this.enableBlur = false,
    this.interactive = false,
    this.accentBorderColor,
    this.tintColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double blurSigma;
  final bool enableBlur;
  final bool interactive;
  final Color? accentBorderColor;
  final Color? tintColor;
  final VoidCallback? onTap;

  @override
  State<BbblGlassCard> createState() => _BbblGlassCardState();
}

class _BbblGlassCardState extends State<BbblGlassCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    final baseTint = widget.tintColor ?? const Color(0xFF0E1422);
    final fillColor = _hovered
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: 0.035),
            baseTint.withValues(alpha: widget.enableBlur ? 0.78 : 0.96),
          )
        : baseTint.withValues(alpha: widget.enableBlur ? 0.72 : 0.92);

    final borderColor = widget.accentBorderColor != null
        ? widget.accentBorderColor!.withValues(alpha: _hovered ? 0.72 : 0.42)
        : Colors.white.withValues(alpha: _hovered ? 0.18 : 0.10);

    Widget surface = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(
        0,
        (widget.interactive && _hovered) ? -1.5 : 0.0,
        0,
      ),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: radius,
        border: Border.all(color: borderColor, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _hovered ? 0.46 : 0.30),
            blurRadius: _hovered ? 22 : 14,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Subtle solid top-edge specular hairline
          Positioned(
            top: 0,
            left: 16,
            right: 16,
            child: IgnorePointer(
              child: Container(
                height: 1,
                color: Colors.white.withValues(alpha: _hovered ? 0.22 : 0.12),
              ),
            ),
          ),
          Padding(
            padding: widget.padding,
            child: widget.child,
          ),
        ],
      ),
    );

    if (widget.enableBlur) {
      surface = ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: widget.blurSigma,
            sigmaY: widget.blurSigma,
          ),
          child: surface,
        ),
      );
    }

    if (!widget.interactive && widget.onTap == null) {
      return surface;
    }

    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.onTap != null
          ? GestureDetector(onTap: widget.onTap, child: surface)
          : surface,
    );
  }
}

/// Smooth GPU-accelerated fade + subtle slide entrance wrapper (flutter-ui-ux pattern).
class BbblFadeSlideIn extends StatefulWidget {
  const BbblFadeSlideIn({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 240),
    this.offset = const Offset(0, 0.04),
  });

  final Widget child;
  final Duration duration;
  final Offset offset;

  @override
  State<BbblFadeSlideIn> createState() => _BbblFadeSlideInState();
}

class _BbblFadeSlideInState extends State<BbblFadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _fade = curved;
    _slide = Tween<Offset>(begin: widget.offset, end: Offset.zero).animate(curved);
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}
