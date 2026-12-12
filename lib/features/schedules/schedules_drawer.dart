import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/app_controller.dart';
import '../../core/models/synced_schedule.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/text_direction_helper.dart';
import '../../widgets/bbbl_button.dart';
import '../../widgets/bbbl_icon.dart';

/// Right-hand modal/drawer for Synced Plans & Shared Countdowns.
class SchedulesDrawer extends StatefulWidget {
  const SchedulesDrawer({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<SchedulesDrawer> createState() => _SchedulesDrawerState();
}

class _SchedulesDrawerState extends State<SchedulesDrawer> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  int _selectedOffsetMinutes = 30;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _titleCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _createPlan() {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;
    final target = DateTime.now().toUtc().add(Duration(minutes: _selectedOffsetMinutes));
    widget.controller.createSchedule(
      title: title,
      note: _noteCtrl.text.trim(),
      scheduledFor: target,
    );
    _titleCtrl.clear();
    _noteCtrl.clear();
  }

  Color _statusColor(ScheduleStatus status) {
    switch (status) {
      case ScheduleStatus.accepted:
        return BbblColors.online;
      case ScheduleStatus.pending:
        return BbblColors.accentCyan;
      case ScheduleStatus.snoozed:
        return BbblColors.warning;
      case ScheduleStatus.declined:
      case ScheduleStatus.cancelled:
        return BbblColors.danger;
      case ScheduleStatus.completed:
        return BbblColors.textMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final schedules = widget.controller.schedules;
    final myId = widget.controller.settings.userId;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      child: SizedBox(
        width: 556,
        height: 610,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: BbblColors.accentCyan.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: BbblColors.accentCyan.withValues(alpha: 0.32),
                      ),
                    ),
                    child: const Center(
                      child: BbblIcon('schedule', size: 17, color: BbblColors.accentCyan),
                    ),
                  ),
                  const SizedBox(width: 11),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Synced Plans & Reminders',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: BbblColors.textPrimary,
                        ),
                      ),
                      Text(
                        'Shared countdowns synced live between both devices',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: BbblColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const BbblIcon('close', size: 17, color: BbblColors.textSecondary),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Create Plan Form
            Padding(
              padding: const EdgeInsets.all(16),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: BbblColors.bg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: BbblColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _titleCtrl,
                      style: const TextStyle(fontSize: 13, color: BbblColors.textPrimary),
                      decoration: const InputDecoration(
                        hintText: 'Plan title (e.g. Valorant ranked, Watch movie)...',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _createPlan(),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _noteCtrl,
                      style: const TextStyle(fontSize: 12.5, color: BbblColors.textPrimary),
                      decoration: const InputDecoration(
                        hintText: 'Optional note...',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _createPlan(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text(
                          'In:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: BbblColors.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        for (final mins in const [15, 30, 60, 120])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _AnimatedTimeChip(
                              label: mins >= 60 ? '${mins ~/ 60}h' : '${mins}m',
                              selected: _selectedOffsetMinutes == mins,
                              onTap: () => setState(() => _selectedOffsetMinutes = mins),
                            ),
                          ),
                        const Spacer(),
                        BbblAnimatedButton(
                          onTap: _createPlan,
                          label: 'Add Plan',
                          iconName: 'plus',
                          isPrimary: true,
                          compact: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Plans List
            Expanded(
              child: schedules.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: BbblColors.surfaceElevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: BbblColors.border),
                            ),
                            child: const Center(
                              child: BbblIcon('schedule', size: 22, color: BbblColors.textMuted),
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'No synced plans yet.',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: BbblColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Create a shared countdown above to notify both of you.',
                            style: TextStyle(fontSize: 11.5, color: BbblColors.textMuted),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: schedules.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (ctx, i) {
                        final s = schedules[i];
                        final color = _statusColor(s.status);
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: BbblColors.bg,
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(
                              color: s.isDue
                                  ? BbblColors.warning.withValues(alpha: 0.75)
                                  : BbblColors.borderSubtle,
                            ),
                            boxShadow: s.isDue
                                ? [
                                    BoxShadow(
                                      color: BbblColors.warning.withValues(alpha: 0.14),
                                      blurRadius: 14,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Directionality(
                                      textDirection:
                                          TextDirectionHelper.detectDirection(s.title),
                                      child: Text(
                                        s.title,
                                        style: TextDirectionHelper.adaptiveStyle(
                                          s.title,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: BbblColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: color.withValues(alpha: 0.45)),
                                    ),
                                    child: Text(
                                      s.status.label,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: color,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (s.note.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  s.note,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: BbblColors.textSecondary,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  const BbblIcon('clock', size: 13, color: BbblColors.accentCyan),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${BbblFormatters.formatScheduleDateTime(s.scheduledFor)} (${BbblFormatters.formatCountdown(s.scheduledFor)})',
                                    style: BbblTheme.monoStyle(
                                      fontSize: 11,
                                      color: s.isDue
                                          ? BbblColors.warning
                                          : BbblColors.textSecondary,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    'by ${s.createdBy == myId ? 'You' : s.createdByName}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: BbblColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 7,
                                runSpacing: 6,
                                children: [
                                  if (s.status == ScheduleStatus.pending)
                                    _AnimatedMiniPill(
                                      label: 'Accept',
                                      color: BbblColors.online,
                                      onTap: () => widget.controller.respondSchedule(
                                        scheduleId: s.id,
                                        status: ScheduleStatus.accepted,
                                      ),
                                    ),
                                  if (s.isActive)
                                    _AnimatedMiniPill(
                                      label: 'Snooze +10m',
                                      color: BbblColors.warning,
                                      onTap: () => widget.controller.respondSchedule(
                                        scheduleId: s.id,
                                        status: ScheduleStatus.snoozed,
                                        snoozeMinutes: 10,
                                      ),
                                    ),
                                  if (s.isActive)
                                    _AnimatedMiniPill(
                                      label: 'Done',
                                      color: BbblColors.accentCyan,
                                      onTap: () => widget.controller.respondSchedule(
                                        scheduleId: s.id,
                                        status: ScheduleStatus.completed,
                                      ),
                                    ),
                                  _AnimatedMiniPill(
                                    label: 'Remove',
                                    color: BbblColors.danger,
                                    onTap: () => widget.controller.cancelSchedule(s.id),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnimatedTimeChip extends StatefulWidget {
  const _AnimatedTimeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_AnimatedTimeChip> createState() => _AnimatedTimeChipState();
}

class _AnimatedTimeChipState extends State<_AnimatedTimeChip> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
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
          scale: _pressed ? 0.94 : (_hovered ? 1.03 : 1.0),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: selected ? 11 : 12,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              gradient: selected
                  ? const LinearGradient(
                      colors: [BbblColors.primary, BbblColors.primaryBright],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
              color: selected
                  ? null
                  : (_hovered ? BbblColors.surfaceHover : BbblColors.surfaceElevated),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? BbblColors.accentCyan.withValues(alpha: 0.72)
                    : (_hovered ? BbblColors.primaryBright.withValues(alpha: 0.55) : BbblColors.border),
                width: selected ? 1.2 : 1.0,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: BbblColors.primary.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  const BbblIcon('check', size: 12, color: Colors.white),
                  const SizedBox(width: 5),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected
                        ? Colors.white
                        : (_hovered ? BbblColors.textPrimary : BbblColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnimatedMiniPill extends StatefulWidget {
  const _AnimatedMiniPill({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_AnimatedMiniPill> createState() => _AnimatedMiniPillState();
}

class _AnimatedMiniPillState extends State<_AnimatedMiniPill> {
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
          scale: _pressed ? 0.94 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: _hovered ? 0.24 : 0.13),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: widget.color.withValues(alpha: _hovered ? 0.72 : 0.38),
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: _hovered ? Colors.white : widget.color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
