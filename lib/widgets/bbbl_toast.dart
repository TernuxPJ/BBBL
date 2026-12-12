import 'package:flutter/material.dart';
import '../core/app_controller.dart';
import '../core/theme/bbbl_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/text_direction_helper.dart';
import 'bbbl_avatar.dart';
import 'bbbl_icon.dart';

/// Telegram Desktop-inspired smooth custom notification toast with fluid
/// slide-in + fade-in + scale-in AND smooth slide-out + fade-out animations.
class BbblToast extends StatefulWidget {
  const BbblToast({
    super.key,
    required this.notice,
    required this.onDismiss,
  });

  final ToastNotice? notice;
  final VoidCallback onDismiss;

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

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 230),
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
      begin: const Offset(0.18, 0.08),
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
            child: GestureDetector(
              onTap: widget.onDismiss,
              child: Container(
                width: 348,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: const Color(0xF5111622),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.42),
                    width: 1,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0xA6000000),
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
                              size: 38,
                            )
                          else
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: accent.withValues(alpha: 0.35)),
                              ),
                              alignment: Alignment.center,
                              child: BbblIcon(
                                notice.isError ? 'shield' : 'nudge',
                                size: 17,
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
                                          fontSize: 13,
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
                                      fontSize: 12.3,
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
                    // Subtle Telegram-style auto-dismiss progress bar
                    AnimatedBuilder(
                      animation: _progressCtrl,
                      builder: (ctx, _) => LinearProgressIndicator(
                        value: (1.0 - _progressCtrl.value).clamp(0.0, 1.0),
                        minHeight: 2.5,
                        backgroundColor: Colors.transparent,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          accent.withValues(alpha: 0.72),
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
    );
  }
}
