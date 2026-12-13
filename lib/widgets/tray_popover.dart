import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_controller.dart';
import '../core/models/user_presence.dart';
import '../core/theme/bbbl_theme.dart';
import '../services/ws_service.dart';
import 'bbbl_icon.dart';

/// OryvexVPN-style custom taskbar/system tray popover card using BBBL's bundled
/// Inter & JetBrainsMono fonts with smooth slide-up + fade entrance animation.
class BbblTrayPopover extends StatefulWidget {
  const BbblTrayPopover({
    super.key,
    required this.controller,
    required this.onShowApp,
    required this.onQuitApp,
  });

  final AppController controller;
  final VoidCallback onShowApp;
  final VoidCallback onQuitApp;

  @override
  State<BbblTrayPopover> createState() => _BbblTrayPopoverState();
}

class _BbblTrayPopoverState extends State<BbblTrayPopover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _enterCtrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _fade = CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.05),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOutCubic));
    _enterCtrl.forward();
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    super.dispose();
  }

  void _cycleStatus() {
    const order = <PresenceStatus>[
      PresenceStatus.online,
      PresenceStatus.busy,
      PresenceStatus.afk,
      PresenceStatus.out,
    ];
    final cur = widget.controller.selfPresence;
    final idx = order.indexOf(cur.status);
    final next = order[(idx + 1) % order.length];
    widget.controller.updatePresence(
      status: next,
      location: next == PresenceStatus.online ? 'At Desk' : cur.location,
      customNote: cur.customNote,
      returnAt: next == PresenceStatus.online ? null : cur.returnAt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final connected = c.connectionState == WsConnectionState.connected;
    final self = c.selfPresence;
    final friend = c.friendPresence;
    final subtitle = friend != null
        ? '${friend.displayName} · ${friend.status.label}'
        : 'Room ${c.settings.roomCode} · Waiting for partner';

    return Scaffold(
      backgroundColor: const Color(0xFF0A0E17),
      body: FadeTransition(
        opacity: _fade,
        child: SlideTransition(
          position: _slide,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0A0E17),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BbblColors.border, width: 1.1),
            ),
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                // Top Status Card (OryvexVPN-style)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F1524),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: BbblColors.border),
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
                              boxShadow: [
                                BoxShadow(
                                  color: (connected ? BbblColors.online : BbblColors.warning)
                                      .withValues(alpha: 0.55),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'BBBL',
                            style: TextStyle(
                              fontFamily: BbblTheme.fontSans,
                              fontFamilyFallback: BbblTheme.fontFallback,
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
                                fontFamilyFallback: BbblTheme.fontFallback,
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
                          fontFamilyFallback: BbblTheme.fontFallback,
                          fontSize: 12,
                          color: BbblColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 11),
                      SizedBox(
                        width: double.infinity,
                        child: _TrayPillButton(
                          label: connected ? 'Quick Nudge Partner' : 'Reconnect Relay',
                          bgColor: connected
                              ? BbblColors.primary.withValues(alpha: 0.16)
                              : const Color(0xFF281217),
                          borderColor: connected
                              ? BbblColors.primaryBright.withValues(alpha: 0.55)
                              : const Color(0xFF7F1D1D),
                          textColor: connected
                              ? BbblColors.accentCyan
                              : const Color(0xFFFCA5A5),
                          onTap: connected
                              ? () => c.sendNudge('Hey! Are you around?')
                              : () => c.connectRelay(),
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
                _TrayActionRow(
                  label: 'Status',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        self.status.label,
                        style: TextStyle(
                          fontFamily: BbblTheme.fontSans,
                          fontFamilyFallback: BbblTheme.fontFallback,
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
                _TrayActionRow(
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

                // Test Chime
                _TrayActionRow(
                  label: 'Test Telegram Notification',
                  trailing: const BbblIcon('nudge', size: 14, color: BbblColors.textSecondary),
                  onTap: c.playTestChime,
                ),

                const Spacer(),

                // Bottom Show App / Quit Buttons (OryvexVPN-style)
                Row(
                  children: [
                    Expanded(
                      child: _TrayPillButton(
                        label: 'Show App',
                        bgColor: const Color(0xFF0E1525),
                        borderColor: BbblColors.border,
                        textColor: BbblColors.textPrimary,
                        onTap: widget.onShowApp,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _TrayPillButton(
                        label: 'Quit',
                        bgColor: const Color(0xFF281217),
                        borderColor: const Color(0xFF7F1D1D),
                        textColor: const Color(0xFFFCA5A5),
                        onTap: widget.onQuitApp,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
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
              fontFamilyFallback: BbblTheme.fontFallback,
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
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _TrayActionRow extends StatefulWidget {
  const _TrayActionRow({
    required this.label,
    required this.trailing,
    required this.onTap,
    this.highlighted = false,
  });

  final String label;
  final Widget trailing;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  State<_TrayActionRow> createState() => _TrayActionRowState();
}

class _TrayActionRowState extends State<_TrayActionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered
                ? const Color(0xFF19243C)
                : (widget.highlighted ? const Color(0xFF131B2E) : Colors.transparent),
            borderRadius: BorderRadius.circular(9),
            border: (widget.highlighted || _hovered)
                ? Border.all(
                    color: _hovered ? BbblColors.primaryBright.withValues(alpha: 0.45) : BbblColors.border,
                  )
                : Border.all(color: Colors.transparent),
          ),
          child: Row(
            children: [
              Text(
                widget.label,
                style: const TextStyle(
                  fontFamily: BbblTheme.fontSans,
                  fontFamilyFallback: BbblTheme.fontFallback,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: BbblColors.textPrimary,
                ),
              ),
              const Spacer(),
              widget.trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _TrayPillButton extends StatefulWidget {
  const _TrayPillButton({
    required this.label,
    required this.bgColor,
    required this.borderColor,
    required this.textColor,
    required this.onTap,
  });

  final String label;
  final Color bgColor;
  final Color borderColor;
  final Color textColor;
  final VoidCallback onTap;

  @override
  State<_TrayPillButton> createState() => _TrayPillButtonState();
}

class _TrayPillButtonState extends State<_TrayPillButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) {
          setState(() => _pressed = false);
          widget.onTap();
        },
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 110),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              color: _hovered
                  ? Color.alphaBlend(Colors.white.withValues(alpha: 0.06), widget.bgColor)
                  : widget.bgColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _hovered
                    ? Color.alphaBlend(Colors.white.withValues(alpha: 0.16), widget.borderColor)
                    : widget.borderColor,
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontFamily: BbblTheme.fontSans,
                fontFamilyFallback: BbblTheme.fontFallback,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: widget.textColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
