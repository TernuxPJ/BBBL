import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_controller.dart';
import '../core/models/user_presence.dart';
import '../core/theme/bbbl_theme.dart';
import '../services/ws_service.dart';
import 'bbbl_icon.dart';

/// OryvexVPN-style custom taskbar/system tray popover card using BBBL's bundled Inter & JetBrainsMono fonts.
class BbblTrayPopover extends StatelessWidget {
  const BbblTrayPopover({
    super.key,
    required this.controller,
    required this.onShowApp,
    required this.onQuitApp,
  });

  final AppController controller;
  final VoidCallback onShowApp;
  final VoidCallback onQuitApp;

  void _cycleStatus() {
    const order = <PresenceStatus>[
      PresenceStatus.online,
      PresenceStatus.busy,
      PresenceStatus.afk,
      PresenceStatus.out,
    ];
    final cur = controller.selfPresence;
    final idx = order.indexOf(cur.status);
    final next = order[(idx + 1) % order.length];
    controller.updatePresence(
      status: next,
      location: next == PresenceStatus.online ? 'At Desk' : cur.location,
      customNote: cur.customNote,
      returnAt: next == PresenceStatus.online ? null : cur.returnAt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final connected = c.connectionState == WsConnectionState.connected;
    final self = c.selfPresence;
    final friend = c.friendPresence;
    final subtitle = friend != null
        ? '${friend.displayName} · ${friend.status.label}'
        : 'Room ${c.settings.roomCode} · Waiting';

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0A0E17),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: BbblColors.border),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            // Top Status Box (OryvexVPN-style)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0E1422),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: BbblColors.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: connected ? BbblColors.online : BbblColors.warning,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'BBBL',
                        style: TextStyle(
                          fontFamily: BbblTheme.fontSans,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: BbblColors.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: (connected ? BbblColors.online : BbblColors.warning)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: (connected ? BbblColors.online : BbblColors.warning)
                                .withValues(alpha: 0.55),
                          ),
                        ),
                        child: Text(
                          connected ? 'Connected' : 'Offline',
                          style: TextStyle(
                            fontFamily: BbblTheme.fontSans,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: connected ? BbblColors.online : BbblColors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: BbblTheme.fontSans,
                      fontSize: 12,
                      color: BbblColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: connected
                          ? () => c.sendNudge('Hey! Are you around?')
                          : () => c.connectRelay(),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: connected
                            ? BbblColors.primary.withValues(alpha: 0.14)
                            : const Color(0xFF281217),
                        foregroundColor: connected
                            ? BbblColors.accentCyan
                            : const Color(0xFFFCA5A5),
                        side: BorderSide(
                          color: connected
                              ? BbblColors.primaryBright.withValues(alpha: 0.5)
                              : const Color(0xFF7F1D1D),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      child: Text(
                        connected ? 'Quick Nudge Partner' : 'Reconnect Relay',
                        style: const TextStyle(
                          fontFamily: BbblTheme.fontSans,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 10),

            // Toggle: Auto Game Detect
            _trayToggleRow(
              label: 'Auto Game Detect',
              value: c.settings.autoGameDetect,
              onChanged: (v) => c.updateSettings(c.settings.copyWith(autoGameDetect: v)),
            ),

            // Action row: Status cycle
            _trayActionRow(
              label: 'Status',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    self.status.label,
                    style: TextStyle(
                      fontFamily: BbblTheme.fontSans,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: BbblColors.forStatus(self.status),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const BbblIcon('chevron_right', size: 13, color: BbblColors.textMuted),
                ],
              ),
              onTap: _cycleStatus,
              highlighted: true,
            ),

            // Toggle: Notifications
            _trayToggleRow(
              label: 'Notifications',
              value: c.settings.notificationsEnabled,
              onChanged: (v) =>
                  c.updateSettings(c.settings.copyWith(notificationsEnabled: v)),
            ),

            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Divider(height: 1, color: BbblColors.borderSubtle),
            ),

            // Copy Room Code
            _trayActionRow(
              label: 'Copy Room',
              trailing: Text(
                c.settings.roomCode,
                style: BbblTheme.monoStyle(fontSize: 12, color: BbblColors.accentCyan),
              ),
              onTap: () {
                Clipboard.setData(ClipboardData(text: c.settings.roomCode));
                c.playTestChime();
              },
            ),

            // Test Sound
            _trayActionRow(
              label: 'Test Chime Sound',
              trailing: const BbblIcon('nudge', size: 14, color: BbblColors.textSecondary),
              onTap: c.playTestChime,
            ),

            const Spacer(),

            // Bottom Show App / Quit Buttons
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: onShowApp,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: const Color(0xFF0E1525),
                      foregroundColor: BbblColors.textPrimary,
                      side: const BorderSide(color: BbblColors.border),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Show App',
                      style: TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: onQuitApp,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: const Color(0xFF281217),
                      foregroundColor: const Color(0xFFFCA5A5),
                      side: const BorderSide(color: Color(0xFF7F1D1D)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Quit',
                      style: TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _trayToggleRow({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontFamily: BbblTheme.fontSans,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: BbblColors.textPrimary,
            ),
          ),
          const Spacer(),
          Transform.scale(
            scale: 0.78,
            alignment: Alignment.centerRight,
            child: Switch(
              value: value,
              activeTrackColor: BbblColors.primary,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _trayActionRow({
    required String label,
    required Widget trailing,
    required VoidCallback onTap,
    bool highlighted = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: highlighted ? const Color(0xFF131B2E) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: highlighted ? Border.all(color: BbblColors.border) : null,
        ),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                fontFamily: BbblTheme.fontSans,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: BbblColors.textPrimary,
              ),
            ),
            const Spacer(),
            trailing,
          ],
        ),
      ),
    );
  }
}
