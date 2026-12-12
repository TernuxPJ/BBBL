import 'package:flutter/material.dart';
import '../core/models/storage_stats.dart';
import '../core/theme/bbbl_theme.dart';
import '../core/utils/formatters.dart';
import 'bbbl_icon.dart';

/// Real-time SQLite Durable Object storage meter card (full mode for Settings, compact mode for Sidebar).
class StorageMeterCard extends StatelessWidget {
  const StorageMeterCard({
    super.key,
    required this.stats,
    this.compact = false,
    this.onTap,
    this.onRefresh,
    this.onClearHistory,
  });

  final StorageStats stats;
  final bool compact;
  final VoidCallback? onTap;
  final VoidCallback? onRefresh;
  final VoidCallback? onClearHistory;

  Color _barColor(double percent) {
    if (percent >= 85) return BbblColors.danger;
    if (percent >= 60) return BbblColors.warning;
    return BbblColors.accentCyan;
  }

  @override
  Widget build(BuildContext context) {
    final barColor = _barColor(stats.usedPercent);

    if (compact) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          decoration: BoxDecoration(
            color: BbblColors.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: BbblColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const BbblIcon('database', size: 13, color: BbblColors.accentCyan),
                  const SizedBox(width: 6),
                  const Text(
                    'SQLite Storage',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: BbblColors.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${BbblFormatters.formatBytes(stats.usedBytes)} / ${BbblFormatters.formatBytes(stats.limitBytes)}',
                    style: BbblTheme.monoStyle(fontSize: 10.5, color: BbblColors.textPrimary),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: stats.ratio.clamp(0.01, 1.0),
                  minHeight: 4,
                  backgroundColor: BbblColors.surfaceElevated,
                  valueColor: AlwaysStoppedAnimation<Color>(barColor),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '${stats.messageCount} msgs • ${stats.photoCount} photos • ${BbblFormatters.formatPercent(stats.usedPercent)} used',
                style: const TextStyle(fontSize: 10.5, color: BbblColors.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BbblColors.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BbblColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const BbblIcon('database', size: 16, color: BbblColors.accentCyan),
              const SizedBox(width: 8),
              const Text(
                'Cloudflare SQLite Database Quota',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: BbblColors.textPrimary,
                ),
              ),
              const Spacer(),
              if (onRefresh != null)
                IconButton(
                  tooltip: 'Refresh Storage Stats',
                  onPressed: onRefresh,
                  icon: const BbblIcon('refresh', size: 15, color: BbblColors.textSecondary),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                BbblFormatters.formatBytes(stats.usedBytes),
                style: BbblTheme.monoStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: BbblColors.textPrimary,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'used of ${BbblFormatters.formatBytes(stats.limitBytes)} free tier',
                style: const TextStyle(fontSize: 12, color: BbblColors.textSecondary),
              ),
              const Spacer(),
              Text(
                BbblFormatters.formatPercent(stats.usedPercent),
                style: BbblTheme.monoStyle(fontSize: 12, color: barColor),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: stats.ratio.clamp(0.008, 1.0),
              minHeight: 7,
              backgroundColor: BbblColors.surfaceElevated,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              _statChip('Remaining', BbblFormatters.formatBytes(stats.remainingBytes)),
              _statChip('Messages', '${stats.messageCount}'),
              _statChip('Photos', '${stats.photoCount}'),
              _statChip('Room Slots', '${stats.peerCount} / ${stats.maxUsers}'),
            ],
          ),
          if (onClearHistory != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: onClearHistory,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BbblColors.danger,
                    side: BorderSide(color: BbblColors.danger.withValues(alpha: 0.45)),
                  ),
                  icon: const BbblIcon('trash', size: 14, color: BbblColors.danger),
                  label: const Text('Clear Room History & Reclaim Space'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _statChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: BbblColors.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: BbblColors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: const TextStyle(fontSize: 11, color: BbblColors.textMuted),
          ),
          Text(
            value,
            style: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.textPrimary),
          ),
        ],
      ),
    );
  }
}
