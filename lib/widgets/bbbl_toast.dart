import 'package:flutter/material.dart';
import '../core/app_controller.dart';
import '../core/theme/bbbl_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/text_direction_helper.dart';
import 'apple_emoji.dart';
import 'bbbl_avatar.dart';
import 'bbbl_icon.dart';

/// Telegram Desktop-style smooth monochrome notification toast with fluid
/// bottom-up easeOutQuart slide + fade, hover-to-pause progress bar,
/// Apple Emoji rendering, and proper Persian/English RTL alignment.
class BbblToast extends StatefulWidget {
  const BbblToast({
    super.key,
    required this.notice,
    required this.onDismiss,
    this.onTap,
    this.isFloatingDesktop = false,
  });

  final ToastNotice? notice;
  final VoidCallback onDismiss;
  final VoidCallback? onTap;
  final bool isFloatingDesktop;

  @override
  State<BbblToast> createState() => _BbblToastState();
}

class _BbblToastState extends State<BbblToast> with TickerProviderStateMixin {
  late final AnimationController _animCtrl;
  late final AnimationController _progressCtrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  late final Animation<double> _scale;

  ToastNotice? _displayed;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _progressCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4600),
    );

    _fade = CurvedAnimation(
      parent: _animCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slide = Tween<Offset>(
      begin: const Offset(0.0, 0.24),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _animCtrl,
        curve: Curves.easeOutQuart,
        reverseCurve: Curves.easeInCubic,
      ),
    );
    _scale = Tween<double>(begin: 0.97, end: 1.0).animate(
      CurvedAnimation(
        parent: _animCtrl,
        curve: Curves.easeOutQuart,
        reverseCurve: Curves.easeInCubic,
      ),
    );

    if (widget.notice != null) {
      _show(widget.notice!);
    }
  }

  @override
  void didUpdateWidget(covariant BbblToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.notice != null && widget.notice?.id != _displayed?.id) {
      _show(widget.notice!);
    } else if (widget.notice == null && _displayed != null) {
      _hide();
    }
  }

  void _show(ToastNotice notice) {
    setState(() => _displayed = notice);
    _animCtrl.forward(from: 0.0);
    _progressCtrl.forward(from: 0.0);
  }

  Future<void> _hide() async {
    _progressCtrl.stop();
    await _animCtrl.reverse();
    if (mounted && widget.notice == null) {
      setState(() => _displayed = null);
    }
  }

  void _onHoverChanged(bool hovered) {
    if (_hovered == hovered) return;
    setState(() => _hovered = hovered);
    if (hovered) {
      _progressCtrl.stop();
    } else if (_displayed != null && _progressCtrl.value < 1.0) {
      _progressCtrl.forward();
    }
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    _progressCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = _displayed;
    if (notice == null) return const SizedBox.shrink();

    final accent = notice.isError ? BbblColors.danger : BbblColors.textPrimary;
    final titleDir = TextDirectionHelper.detectDirection(notice.title);
    final msgDir = TextDirectionHelper.detectDirection(notice.message);

    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: ScaleTransition(
          scale: _scale,
          alignment: Alignment.bottomRight,
          child: Material(
            color: Colors.transparent,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => _onHoverChanged(true),
              onExit: (_) => _onHoverChanged(false),
              child: GestureDetector(
                onTap: widget.onTap ?? widget.onDismiss,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  width: widget.isFloatingDesktop ? double.infinity : 360,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: _hovered
                        ? const Color(0xFF202026)
                        : const Color(0xFF17171B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: notice.isError
                          ? BbblColors.danger.withValues(alpha: _hovered ? 0.9 : 0.7)
                          : (_hovered ? const Color(0xFF3A3A46) : const Color(0xFF2A2A32)),
                      width: 1.0,
                    ),
                    boxShadow: widget.isFloatingDesktop
                        ? null
                        : const [
                            BoxShadow(
                              color: Color(0x99000000),
                              blurRadius: 22,
                              offset: Offset(0, 8),
                            ),
                          ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(13, 12, 10, 11),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (notice.senderName != null)
                              BbblAvatar(
                                displayName: notice.senderName!,
                                avatarData: notice.senderAvatar,
                                status: notice.senderStatus,
                                size: 42,
                              )
                            else
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: notice.isError
                                      ? BbblColors.danger.withValues(alpha: 0.18)
                                      : const Color(0xFF26262E),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: notice.isError
                                        ? BbblColors.danger.withValues(alpha: 0.55)
                                        : const Color(0xFF3E3E4A),
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: BbblIcon(
                                  notice.isError ? 'shield' : 'nudge',
                                  size: 18,
                                  color: accent,
                                ),
                              ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Directionality(
                                          textDirection: titleDir,
                                          child: AppleEmojiText(
                                            notice.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textDirection: titleDir,
                                            style: TextDirectionHelper.adaptiveStyle(
                                              notice.title,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: BbblColors.textPrimary,
                                              height: 1.25,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        BbblFormatters.formatMessageTime(notice.timestamp),
                                        style: BbblTheme.monoStyle(
                                          fontSize: 10.5,
                                          color: BbblColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  SizedBox(
                                    width: double.infinity,
                                    child: Directionality(
                                      textDirection: msgDir,
                                      child: AppleEmojiText(
                                        notice.message,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        textDirection: msgDir,
                                        style: TextDirectionHelper.adaptiveStyle(
                                          notice.message,
                                          fontSize: 12.4,
                                          color: BbblColors.textSecondary,
                                          height: 1.38,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              onPressed: widget.onDismiss,
                              icon: const BbblIcon('close', size: 13, color: BbblColors.textMuted),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                            ),
                          ],
                        ),
                      ),
                      // Telegram-style auto-dismiss progress bar (pauses cleanly on hover)
                      AnimatedBuilder(
                        animation: _progressCtrl,
                        builder: (ctx, _) => LinearProgressIndicator(
                          value: (1.0 - _progressCtrl.value).clamp(0.0, 1.0),
                          minHeight: 2.2,
                          backgroundColor: Colors.transparent,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            accent.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
