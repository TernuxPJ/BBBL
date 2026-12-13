import 'package:flutter/material.dart';
import '../core/models/user_presence.dart';
import '../core/theme/bbbl_theme.dart';
import '../core/utils/image_compressor.dart';

/// Circular profile avatar with live status ring dot and initials fallback.
class BbblAvatar extends StatelessWidget {
  const BbblAvatar({
    super.key,
    required this.displayName,
    this.avatarData,
    this.status,
    this.size = 42,
  });

  final String displayName;
  final String? avatarData;
  final PresenceStatus? status;
  final double size;

  @override
  Widget build(BuildContext context) {
    final bytes = ImageCompressor.decodeDataUri(avatarData);
    final initial = displayName.trim().isNotEmpty
        ? displayName.trim().characters.first.toUpperCase()
        : 'B';

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: BbblColors.surfaceElevated,
              border: Border.all(
                color: status != null
                    ? BbblColors.forStatus(status!).withValues(alpha: 0.55)
                    : BbblColors.border,
                width: 1.5,
              ),
            ),
            child: ClipOval(
              child: bytes != null
                  ? Image.memory(
                      bytes,
                      width: size,
                      height: size,
                      cacheWidth: (size * 2).round(),
                      cacheHeight: (size * 2).round(),
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.low,
                      gaplessPlayback: true,
                    )
                  : Center(
                      child: Text(
                        initial,
                        style: TextStyle(
                          fontSize: size * 0.42,
                          fontWeight: FontWeight.w700,
                          color: BbblColors.accentCyan,
                        ),
                      ),
                    ),
            ),
          ),
          if (status != null)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: size * 0.30,
                height: size * 0.30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: BbblColors.forStatus(status!),
                  border: Border.all(color: BbblColors.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
