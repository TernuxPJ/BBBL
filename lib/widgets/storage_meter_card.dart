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
    this.relayUrl,
    this.roomCode,
    this.isConnected = false,
    this.onTap,
    this.onRefresh,
    this.onClearHistory,
  });

  final StorageStats stats;
  final bool compact;
  final String? relayUrl;
  final String? roomCode;
  final bool isConnected;
  final VoidCallback? onTap;
  final VoidCallback? onRefresh;
  final VoidCallback? onClearHistory;

  Color _barColor(double percent) {
    if (percent >= 85) return BbblColors.danger;
    if (percent >= 60) return BbblColors.warning;
    return BbblColors.primary;
  }

  String _extractWorkerHost(String? url) {
    if (url == null || url.trim().isEmpty) return 'No relay configured';
    final uri = Uri.tryParse(url.trim());
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    return url.trim();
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
                  const BbblIcon('database', size: 13, color: BbblColors.textPrimary),
                  const SizedBox(width: 6),
                  const Text(
                    'SQLite DB',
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
                '${stats.messageCount} msgs • ${stats.photoCount} photos • ${BbblFormatters.formatPercent(stats.usedPercent)}',
                style: const TextStyle(fontSize: 10.5, color: BbblColors.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    final workerHost = _extractWorkerHost(relayUrl);
    final activeRoom = stats.roomCode.isNotEmpty
        ? stats.roomCode
        : ((roomCode ?? '').trim().isNotEmpty ? roomCode!.trim().toUpperCase() : 'BBBL-01');
    final liveColor = isConnected ? BbblColors.online : BbblColors.textMuted;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: BbblColors.bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BbblColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: BbblColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: BbblColors.border),
                ),
                child: const Center(
                  child: BbblIcon('database', size: 15, color: BbblColors.textPrimary),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Active Room SQLite Database',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: BbblColors.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: liveColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: liveColor.withValues(alpha: 0.45)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: liveColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                isConnected ? 'Live' : 'Offline',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: liveColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$workerHost  •  #$activeRoom',
                      overflow: TextOverflow.ellipsis,
                      style: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.textMuted),
                    ),
                  ],
                ),
              ),
              if (onRefresh != null)
                OutlinedButton.icon(
                  onPressed: onRefresh,
                  icon: const BbblIcon('refresh', size: 13, color: BbblColors.textPrimary),
                  label: const Text('Refresh'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                BbblFormatters.formatBytes(stats.usedBytes),
                style: BbblTheme.monoStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: BbblColors.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'used of ${BbblFormatters.formatBytes(stats.limitBytes)} SQLite quota',
                style: const TextStyle(fontSize: 12, color: BbblColors.textSecondary),
              ),
              const Spacer(),
              Text(
                BbblFormatters.formatPercent(stats.usedPercent),
                style: BbblTheme.monoStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: barColor,
                ),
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
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _statChip('Remaining', BbblFormatters.formatBytes(stats.remainingBytes)),
              _statChip('Messages', '${stats.messageCount}'),
              _statChip('Photos', '${stats.photoCount}'),
              _statChip('Voice', '${stats.voiceCount}'),
              _statChip('Tasks', '${stats.scheduleCount}'),
              _statChip('Live Sockets', '${stats.onlineSockets}'),
              _statChip('Room Slots', '${stats.peerCount} / ${stats.maxUsers}'),
            ],
          ),
          if (stats.updatedAt != null) ...[
            const SizedBox(height: 10),
            Text(
              '${stats.dbEngine} • Synced at ${BbblFormatters.formatMessageTime(stats.updatedAt!)}',
              style: BbblTheme.monoStyle(fontSize: 10.5, color: BbblColors.textMuted),
            ),
          ],
          if (onClearHistory != null) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
            style: BbblTheme.monoStyle(
              fontSize: 11.2,
              fontWeight: FontWeight.w600,
              color: BbblColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
