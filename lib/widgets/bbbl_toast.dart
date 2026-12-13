import 'package:flutter/material.dart';
import '../core/app_controller.dart';
import '../core/theme/bbbl_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/text_direction_helper.dart';
import 'bbbl_avatar.dart';
import 'bbbl_icon.dart';

/// Telegram Desktop-inspired smooth custom notification toast with fluid
/// slide-in + fade-in + scale-in AND smooth slide-out + fade-out animations.
/// Works both inline inside BBBL and as a standalone floating desktop popup
/// at the bottom-right corner of Windows when BBBL is minimized to the tray.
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
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _progressCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    );

    _fade = CurvedAnimation(
      parent: _animCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slide = Tween<Offset>(
      begin: const Offset(0.20, 0.06),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _animCtrl,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      ),
    );
    _scale = Tween<double>(begin: 0.94, end: 1.0).animate(
      CurvedAnimation(
        parent: _animCtrl,
        curve: Curves.easeOutCubic,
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

    final accent = notice.isError ? BbblColors.danger : BbblColors.accentCyan;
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
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: GestureDetector(
                onTap: widget.onTap ?? widget.onDismiss,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: widget.isFloatingDesktop ? double.infinity : 352,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: _hovered
                        ? const Color(0xFA141B2B)
                        : const Color(0xF70E1320),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _hovered
                          ? accent.withValues(alpha: 0.72)
                          : accent.withValues(alpha: 0.45),
                      width: 1.1,
                    ),
                    boxShadow: widget.isFloatingDesktop
                        ? null
                        : const [
                            BoxShadow(
                              color: Color(0xB3000000),
                              blurRadius: 24,
                              offset: Offset(0, 10),
                            ),
                          ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(13, 12, 10, 11),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (notice.senderName != null)
                              BbblAvatar(
                                displayName: notice.senderName!,
                                avatarData: notice.senderAvatar,
                                status: notice.senderStatus,
                                size: 40,
                              )
                            else
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(color: accent.withValues(alpha: 0.38)),
                                ),
                                alignment: Alignment.center,
                                child: BbblIcon(
                                  notice.isError ? 'shield' : 'nudge',
                                  size: 18,
                                  color: accent,
                                ),
                              ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          notice.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontFamily: BbblTheme.fontSans,
                                            fontFamilyFallback: BbblTheme.fontFallback,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: BbblColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        BbblFormatters.formatMessageTime(notice.timestamp),
                                        style: BbblTheme.monoStyle(
                                          fontSize: 10,
                                          color: BbblColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Directionality(
                                    textDirection: msgDir,
                                    child: Text(
                                      notice.message,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextDirectionHelper.adaptiveStyle(
                                        notice.message,
                                        fontSize: 12.4,
                                        color: BbblColors.textSecondary,
                                        height: 1.38,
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
                      // Telegram-style auto-dismiss progress bar
                      AnimatedBuilder(
                        animation: _progressCtrl,
                        builder: (ctx, _) => LinearProgressIndicator(
                          value: (1.0 - _progressCtrl.value).clamp(0.0, 1.0),
                          minHeight: 2.5,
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
