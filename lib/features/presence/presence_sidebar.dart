import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/app_controller.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/models/user_presence.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/text_direction_helper.dart';
import '../../services/audio_stt_service.dart';
import '../../services/ws_service.dart';
import '../../widgets/bbbl_avatar.dart';
import '../../widgets/bbbl_button.dart';
import '../../widgets/bbbl_glass.dart';
import '../../widgets/bbbl_icon.dart';
import '../../widgets/status_badge.dart';
import '../../widgets/storage_meter_card.dart';

/// Left desktop sidebar: Brand header, Friend presence card + Nudge,
/// Self status/location/return/voice controls, detected game pill, and compact SQLite meter.
class PresenceSidebar extends StatefulWidget {
  const PresenceSidebar({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    required this.onOpenSchedules,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSchedules;

  @override
  State<PresenceSidebar> createState() => _PresenceSidebarState();
}

class _PresenceSidebarState extends State<PresenceSidebar> {
  final TextEditingController _noteCtrl = TextEditingController();
  bool _recordingVoiceStatus = false;
  double _micLevel = 0.0;
  StreamSubscription<double>? _levelSub;
  Timer? _countdownTicker;

  @override
  void initState() {
    super.initState();
    _levelSub = widget.controller.audioStt.levelStream.listen((lvl) {
      if (mounted && _recordingVoiceStatus) {
        setState(() => _micLevel = lvl);
      }
    });
    _countdownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _levelSub?.cancel();
    _countdownTicker?.cancel();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleVoiceStatus() async {
    final stt = widget.controller.audioStt;
    final settings = widget.controller.settings;

    if (_recordingVoiceStatus) {
      setState(() => _recordingVoiceStatus = false);
      final res = await stt.stopAndTranscribe(languageCode: settings.sttLanguage, apiKey: settings.sttApiKey);
      if (!mounted) return;
      if (res.success && res.transcript.isNotEmpty) {
        widget.controller.applyVoiceStatusTranscript(res.transcript);
      } else {
        widget.controller.showToast(
          title: 'Voice Status',
          message: res.errorMessage ?? 'Could not transcribe voice status.',
          isError: !(res.errorMessage ?? '').startsWith('Windows Voice Typing'),
        );
      }
      return;
    }

    final started = await stt.startRecording(deviceId: settings.selectedMicDeviceId);
    if (!mounted) return;
    if (!started) {
      widget.controller.showToast(
        title: 'Microphone Unavailable',
        message: stt.statusDetail,
        isError: true,
      );
      if (stt.health == MicHealthState.permissionDenied) {
        widget.onOpenSettings();
      }
      return;
    }
    setState(() => _recordingVoiceStatus = true);
  }

  void _showNudgeDialog() {
    final customCtrl = TextEditingController();
    showBbblAnimatedDialog<void>(
      context: context,
      barrierLabel: 'Send Nudge',
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            BbblIcon('nudge', size: 18, color: BbblColors.accentCyan),
            SizedBox(width: 8),
            Text('Send a Nudge', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ],
        ),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: BbblConstants.quickNudges.map((reason) {
                  return ActionChip(
                    label: Text(
                      reason,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                    backgroundColor: BbblColors.surfaceElevated,
                    side: const BorderSide(color: BbblColors.border),
                    onPressed: () {
                      widget.controller.sendNudge(reason);
                      Navigator.of(ctx).pop();
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: customCtrl,
                decoration: const InputDecoration(
                  hintText: 'Or type a custom nudge...',
                ),
                onSubmitted: (val) {
                  if (val.trim().isNotEmpty) {
                    widget.controller.sendNudge(val.trim());
                    Navigator.of(ctx).pop();
                  }
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final text = customCtrl.text.trim();
              widget.controller.sendNudge(
                text.isEmpty ? BbblConstants.quickNudges.first : text,
              );
              Navigator.of(ctx).pop();
            },
            child: const Text('Send Nudge'),
          ),
        ],
      ),
    );
  }

  void _setReturnCountdown(int? minutes) {
    final self = widget.controller.selfPresence;
    final returnAt = minutes == null
        ? null
        : DateTime.now().toUtc().add(Duration(minutes: minutes));
    widget.controller.updatePresence(
      status: minutes == null ? PresenceStatus.online : PresenceStatus.afk,
      location: minutes == null ? 'At Desk' : self.location,
      customNote: self.customNote,
      returnAt: returnAt,
    );
  }

  void _showCustomReturnDialog() {
    final self = widget.controller.selfPresence;
    final hoursCtrl = TextEditingController(text: '0');
    final minsCtrl = TextEditingController(text: '25');
    final noteCtrl = TextEditingController(text: self.customNote);
    PresenceStatus chosenStatus =
        self.status == PresenceStatus.online ? PresenceStatus.afk : self.status;
    DateTime? exactLocal;

    DateTime resolveUtc() {
      final now = DateTime.now();
      if (exactLocal != null) {
        var dt = exactLocal!;
        if (!dt.isAfter(now)) dt = dt.add(const Duration(days: 1));
        return dt.toUtc();
      }
      final h = (int.tryParse(hoursCtrl.text.trim()) ?? 0).clamp(0, 168);
      final m = (int.tryParse(minsCtrl.text.trim()) ?? 0).clamp(0, 59);
      final total = (h * 60 + m).clamp(1, 10080);
      return now.toUtc().add(Duration(minutes: total));
    }

    showBbblAnimatedDialog<void>(
      context: context,
      barrierLabel: 'Custom Status Time',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final targetUtc = resolveUtc();
          return AlertDialog(
            title: const Row(
              children: [
                BbblIcon('clock', size: 18, color: BbblColors.accentCyan),
                SizedBox(width: 8),
                Text(
                  'Custom Status & Return Time',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: BbblColors.textPrimary,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Status',
                    style: TextStyle(fontSize: 11.5, color: BbblColors.textSecondary),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      PresenceStatus.afk,
                      PresenceStatus.busy,
                      PresenceStatus.out,
                    ].map((st) {
                      final active = chosenStatus == st;
                      final col = BbblColors.forStatus(st);
                      return InkWell(
                        onTap: () => setModalState(() => chosenStatus = st),
                        borderRadius: BorderRadius.circular(8),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: active
                                ? col.withValues(alpha: 0.22)
                                : BbblColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: active ? col : BbblColors.border,
                            ),
                          ),
                          child: Text(
                            st.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                              color: active ? Colors.white : BbblColors.textSecondary,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      SizedBox(
                        width: 78,
                        child: TextField(
                          controller: hoursCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          style: BbblTheme.monoStyle(
                            fontSize: 13,
                            color: BbblColors.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Hours',
                            isDense: true,
                          ),
                          onChanged: (_) => setModalState(() => exactLocal = null),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 82,
                        child: TextField(
                          controller: minsCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          style: BbblTheme.monoStyle(
                            fontSize: 13,
                            color: BbblColors.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Minutes',
                            isDense: true,
                          ),
                          onChanged: (_) => setModalState(() => exactLocal = null),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final now = DateTime.now();
                            final picked = await showTimePicker(
                              context: ctx,
                              initialTime: TimeOfDay.fromDateTime(
                                exactLocal ?? now.add(const Duration(minutes: 30)),
                              ),
                            );
                            if (picked == null) return;
                            var dt = DateTime(
                              now.year,
                              now.month,
                              now.day,
                              picked.hour,
                              picked.minute,
                            );
                            if (!dt.isAfter(now)) {
                              dt = dt.add(const Duration(days: 1));
                            }
                            setModalState(() => exactLocal = dt);
                          },
                          icon: const BbblIcon('clock', size: 14, color: BbblColors.accentCyan),
                          label: Text(
                            exactLocal != null
                                ? BbblFormatters.formatMessageTime(exactLocal!.toUtc())
                                : 'Pick Clock',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    style: const TextStyle(fontSize: 12.5, color: BbblColors.textPrimary),
                    decoration: const InputDecoration(
                      labelText: 'Optional Status Note',
                      hintText: 'e.g. Eating dinner, At gym...',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 11),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: BbblColors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BbblColors.primaryBright.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      'Back at ${BbblFormatters.formatScheduleDateTime(targetUtc)} (${BbblFormatters.formatCountdown(targetUtc)})',
                      style: BbblTheme.monoStyle(
                        fontSize: 11.5,
                        color: BbblColors.accentCyan,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              BbblAnimatedButton(
                onTap: () {
                  widget.controller.updatePresence(
                    status: chosenStatus,
                    location: self.location,
                    customNote: noteCtrl.text.trim(),
                    returnAt: resolveUtc(),
                  );
                  Navigator.of(ctx).pop();
                },
                label: 'Set Return Time',
                iconName: 'check',
                isPrimary: true,
                compact: true,
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final self = c.selfPresence;
    final friend = c.friendPresence;
    final connected = c.connectionState == WsConnectionState.connected;

    return Container(
      width: 300,
      decoration: BoxDecoration(
        color: const Color(0xCC0B101B),
        border: Border(right: BorderSide(color: Colors.white.withValues(alpha: 0.09))),
      ),
      child: Column(
        children: [
          // Top Brand Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: Image.asset(
                    'assets/branding/bbbl_logo.png',
                    width: 34,
                    height: 34,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'BBBL',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: BbblColors.textPrimary,
                        ),
                      ),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: connected
                                  ? BbblColors.online
                                  : (c.connectionState == WsConnectionState.roomFull
                                      ? BbblColors.danger
                                      : BbblColors.warning),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            c.settings.roomCode,
                            style: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.textMuted),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Synced Plans (${c.activeScheduleCount})',
                  onPressed: widget.onOpenSchedules,
                  icon: Badge(
                    isLabelVisible: c.activeScheduleCount > 0,
                    backgroundColor: BbblColors.primary,
                    label: Text('${c.activeScheduleCount}', style: const TextStyle(fontSize: 10)),
                    child: const BbblIcon('schedule', size: 18, color: BbblColors.textSecondary),
                  ),
                ),
                IconButton(
                  tooltip: 'Settings & Relay',
                  onPressed: widget.onOpenSettings,
                  icon: const BbblIcon('settings', size: 18, color: BbblColors.textSecondary),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                // FRIEND CARD
                _sectionLabel('PARTNER (2-PERSON ROOM)'),
                const SizedBox(height: 8),
                _buildFriendCard(friend, connected),

                const SizedBox(height: 18),

                // SELF PRESENCE CONTROLS
                _sectionLabel('YOUR STATUS'),
                const SizedBox(height: 8),
                _buildSelfCard(self, c.detectedGame),

                const SizedBox(height: 14),

                // VOICE STATUS BUTTON
                _buildVoiceStatusCard(),
              ],
            ),
          ),

          // COMPACT SQLITE STORAGE INDICATOR
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: StorageMeterCard(
              stats: c.storageStats,
              compact: true,
              onTap: widget.onOpenSettings,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: BbblColors.textMuted,
      ),
    );
  }

  Widget _buildFriendCard(UserPresence? friend, bool connected) {
    if (friend == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: BbblColors.bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: BbblColors.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                BbblIcon('user', size: 16, color: BbblColors.textMuted),
                SizedBox(width: 8),
                Text(
                  'Waiting for partner...',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: BbblColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              connected
                  ? 'Share room code ${widget.controller.settings.roomCode} & your Relay URL. Max 2 people per room.'
                  : 'Deploy or connect a Cloudflare Relay in Settings to pair up.',
              style: const TextStyle(fontSize: 11.5, color: BbblColors.textMuted, height: 1.4),
            ),
          ],
        ),
      );
    }

    final noteDir = TextDirectionHelper.detectDirection(friend.customNote);
    final hasReturn = friend.returnAt != null && friend.returnAt!.isAfter(DateTime.now().toUtc());

    return Container(
      padding: const EdgeInsets.all(13),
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
              BbblAvatar(
                displayName: friend.displayName,
                avatarData: friend.avatarData,
                status: friend.status,
                size: 42,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      friend.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    StatusBadge(status: friend.status, compact: true),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Nudge ${friend.displayName}',
                onPressed: connected ? _showNudgeDialog : null,
                style: IconButton.styleFrom(
                  backgroundColor: BbblColors.accentSoft,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                icon: const BbblIcon('nudge', size: 16, color: BbblColors.accentCyan),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                friend.location,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: BbblColors.textSecondary,
                ),
              ),
              const Spacer(),
              Text(
                friend.isOnline
                    ? 'Active'
                    : 'Seen ${BbblFormatters.formatRelativeLastSeen(friend.lastSeen)}',
                style: const TextStyle(fontSize: 11, color: BbblColors.textMuted),
              ),
            ],
          ),
          if (friend.customNote.isNotEmpty) ...[
            const SizedBox(height: 7),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: BbblColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Directionality(
                textDirection: noteDir,
                child: Text(
                  friend.customNote,
                  style: TextDirectionHelper.adaptiveStyle(
                    friend.customNote,
                    fontSize: 12,
                    color: BbblColors.textPrimary,
                  ),
                ),
              ),
            ),
          ],
          if (hasReturn) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const BbblIcon('clock', size: 13, color: BbblColors.warning),
                const SizedBox(width: 6),
                Text(
                  'Back in ${BbblFormatters.formatCountdown(friend.returnAt!)}',
                  style: BbblTheme.monoStyle(fontSize: 11.5, color: BbblColors.warning),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSelfCard(UserPresence self, String? detectedGame) {
    final c = widget.controller;
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: BbblColors.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BbblColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BbblAvatar(
                displayName: c.settings.displayName,
                avatarData: c.settings.avatarData,
                status: self.status,
                size: 36,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.settings.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                    Text(
                      self.location,
                      style: const TextStyle(fontSize: 11.5, color: BbblColors.textMuted),
                    ),
                  ],
                ),
              ),
              StatusBadge(status: self.status, compact: true),
            ],
          ),
          if (detectedGame != null) ...[
            const SizedBox(height: 9),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: BbblColors.gaming.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: BbblColors.gaming.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const BbblIcon('gamepad', size: 14, color: BbblColors.gaming),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Playing $detectedGame',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.gaming,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 11),
          // Status quick chips
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              PresenceStatus.online,
              PresenceStatus.busy,
              PresenceStatus.afk,
              PresenceStatus.out,
            ].map((st) {
              final selected = self.status == st;
              final color = BbblColors.forStatus(st);
              return InkWell(
                onTap: () => c.updatePresence(
                  status: st,
                  location: st == PresenceStatus.online ? 'At Desk' : self.location,
                  customNote: self.customNote,
                  returnAt: st == PresenceStatus.online ? null : self.returnAt,
                ),
                borderRadius: BorderRadius.circular(8),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                  decoration: BoxDecoration(
                    color: selected ? color.withValues(alpha: 0.22) : BbblColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: selected ? color : BbblColors.border,
                    ),
                    boxShadow: selected
                        ? [
                            BoxShadow(
                              color: color.withValues(alpha: 0.22),
                              blurRadius: 10,
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    st.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? Colors.white : BbblColors.textSecondary,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          // Location dropdown
          DropdownButtonFormField<String>(
            initialValue: BbblConstants.quickLocations.contains(self.location)
                ? self.location
                : BbblConstants.quickLocations.first,
            isDense: true,
            dropdownColor: BbblColors.surfaceElevated,
            iconEnabledColor: BbblColors.textSecondary,
            style: const TextStyle(fontSize: 12.5, color: BbblColors.textPrimary),
            decoration: const InputDecoration(
              labelText: 'Location',
              labelStyle: TextStyle(fontSize: 11.5, color: BbblColors.textSecondary),
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            items: BbblConstants.quickLocations
                .map((loc) => DropdownMenuItem(
                      value: loc,
                      child: Text(
                        loc,
                        style: const TextStyle(fontSize: 12.5, color: BbblColors.textPrimary),
                      ),
                    ))
                .toList(),
            onChanged: (loc) {
              if (loc == null) return;
              c.updatePresence(
                status: self.status,
                location: loc,
                customNote: self.customNote,
                returnAt: self.returnAt,
              );
            },
          ),
          const SizedBox(height: 9),
          // Return countdown quick buttons
          Row(
            children: [
              const Text('BRB:', style: TextStyle(fontSize: 11, color: BbblColors.textMuted)),
              const SizedBox(width: 6),
              for (final mins in const [10, 30, 60])
                Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: InkWell(
                    onTap: () => _setReturnCountdown(mins),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                      decoration: BoxDecoration(
                        color: BbblColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: BbblColors.borderSubtle),
                      ),
                      child: Text(
                        '${mins}m',
                        style: BbblTheme.monoStyle(fontSize: 10.5, color: BbblColors.textSecondary),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 5),
                child: InkWell(
                  onTap: _showCustomReturnDialog,
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: BbblColors.primary.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: BbblColors.primaryBright.withValues(alpha: 0.55),
                      ),
                    ),
                    child: const Text(
                      'Custom',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.accentCyan,
                      ),
                    ),
                  ),
                ),
              ),
              if (self.returnAt != null)
                InkWell(
                  onTap: () => _setReturnCountdown(null),
                  child: const Text(
                    'Clear',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: BbblColors.danger,
                    ),
                  ),
                ),
            ],
          ),
          if (self.returnAt != null) ...[
            const SizedBox(height: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: BbblColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: BbblColors.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const BbblIcon('clock', size: 12, color: BbblColors.warning),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Back ${BbblFormatters.formatCountdown(self.returnAt!)} (${BbblFormatters.formatMessageTime(self.returnAt!)})',
                      style: BbblTheme.monoStyle(fontSize: 10.8, color: BbblColors.warning),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 9),
          // Custom note input
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _noteCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: 'Set a short status note...',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  onSubmitted: (val) {
                    c.updatePresence(
                      status: self.status,
                      location: self.location,
                      customNote: val.trim(),
                      returnAt: self.returnAt,
                    );
                    _noteCtrl.clear();
                  },
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Update Note',
                onPressed: () {
                  c.updatePresence(
                    status: self.status,
                    location: self.location,
                    customNote: _noteCtrl.text.trim(),
                    returnAt: self.returnAt,
                  );
                  _noteCtrl.clear();
                },
                style: IconButton.styleFrom(
                  backgroundColor: BbblColors.surfaceElevated,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const BbblIcon('check', size: 15, color: BbblColors.accentCyan),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVoiceStatusCard() {
    final lang = widget.controller.settings.sttLanguage;
    return BbblGlassCard(
      padding: const EdgeInsets.all(12),
      borderRadius: 14,
      interactive: true,
      accentBorderColor: _recordingVoiceStatus ? BbblColors.danger : BbblColors.accentCyan,
      tintColor: _recordingVoiceStatus ? const Color(0xFF241017) : const Color(0xFF0E1422),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: BbblAnimatedButton(
                  onTap: _toggleVoiceStatus,
                  label: _recordingVoiceStatus ? 'Stop & Apply Status' : 'Voice Status ($lang)',
                  iconName: _recordingVoiceStatus ? 'mic_off' : 'mic',
                  isPrimary: _recordingVoiceStatus,
                  accentColor: _recordingVoiceStatus ? BbblColors.danger : BbblColors.accentCyan,
                  isPulsing: _recordingVoiceStatus,
                  compact: true,
                ),
              ),
            ],
          ),
          if (_recordingVoiceStatus) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: _micLevel.clamp(0.08, 1.0),
                minHeight: 5,
                backgroundColor: BbblColors.surface,
                valueColor: const AlwaysStoppedAnimation<Color>(BbblColors.danger),
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Speak naturally (e.g. "Kitchen, back in 15 min" or "میرم آشپزخونه ۱۰ دقیقه دیگه میام")',
              style: TextStyle(fontSize: 10.5, color: BbblColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}
