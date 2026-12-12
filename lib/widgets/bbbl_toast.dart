import 'package:flutter/material.dart';
import '../core/app_controller.dart';
import '../core/theme/bbbl_theme.dart';
import 'bbbl_icon.dart';

/// Floating in-app notification banner for nudges, voice updates, and errors.
class BbblToast extends StatelessWidget {
  const BbblToast({
    super.key,
    required this.notice,
    required this.onDismiss,
  });

  final ToastNotice notice;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final accent = notice.isError ? BbblColors.danger : BbblColors.accentCyan;
    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: BbblColors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accent.withValues(alpha: 0.5)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x88000000),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 3,
              height: 32,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    notice.title,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: BbblColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    notice.message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: BbblColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: onDismiss,
              icon: const BbblIcon('close', size: 14, color: BbblColors.textMuted),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}
