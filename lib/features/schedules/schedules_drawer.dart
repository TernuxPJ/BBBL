import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/app_controller.dart';
import '../../core/models/synced_schedule.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/text_direction_helper.dart';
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
        width: 540,
        height: 600,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              child: Row(
                children: [
                  const BbblIcon('schedule', size: 19, color: BbblColors.accentCyan),
                  const SizedBox(width: 10),
                  const Text(
                    'Synced Plans & Reminders',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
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
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: BbblColors.bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BbblColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _titleCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Plan title (e.g. Valorant ranked, Watch movie)...',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _noteCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Optional note...',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Text(
                          'In:',
                          style: TextStyle(fontSize: 12, color: BbblColors.textSecondary),
                        ),
                        const SizedBox(width: 8),
                        for (final mins in const [15, 30, 60, 120])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                mins >= 60 ? '${mins ~/ 60}h' : '${mins}m',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              selected: _selectedOffsetMinutes == mins,
                              onSelected: (_) =>
                                  setState(() => _selectedOffsetMinutes = mins),
                              selectedColor: BbblColors.primary.withValues(alpha: 0.25),
                              backgroundColor: BbblColors.surfaceElevated,
                              side: const BorderSide(color: BbblColors.border),
                            ),
                          ),
                        const Spacer(),
                        ElevatedButton.icon(
                          onPressed: _createPlan,
                          icon: const BbblIcon('plus', size: 14, color: Colors.white),
                          label: const Text('Add Plan'),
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
                  ? const Center(
                      child: Text(
                        'No synced plans yet.',
                        style: TextStyle(fontSize: 13, color: BbblColors.textMuted),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: schedules.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (ctx, i) {
                        final s = schedules[i];
                        final color = _statusColor(s.status);
                        return Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: BbblColors.bg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: s.isDue ? BbblColors.warning : BbblColors.borderSubtle,
                            ),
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
                                        ),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: color.withValues(alpha: 0.4)),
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
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  if (s.status == ScheduleStatus.pending)
                                    _miniAction(
                                      'Accept',
                                      BbblColors.online,
                                      () => widget.controller.respondSchedule(
                                        scheduleId: s.id,
                                        status: ScheduleStatus.accepted,
                                      ),
                                    ),
                                  if (s.isActive)
                                    _miniAction(
                                      'Snooze +10m',
                                      BbblColors.warning,
                                      () => widget.controller.respondSchedule(
                                        scheduleId: s.id,
                                        status: ScheduleStatus.snoozed,
                                        snoozeMinutes: 10,
                                      ),
                                    ),
                                  if (s.isActive)
                                    _miniAction(
                                      'Done',
                                      BbblColors.accentCyan,
                                      () => widget.controller.respondSchedule(
                                        scheduleId: s.id,
                                        status: ScheduleStatus.completed,
                                      ),
                                    ),
                                  _miniAction(
                                    'Remove',
                                    BbblColors.danger,
                                    () => widget.controller.cancelSchedule(s.id),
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

  Widget _miniAction(String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
        ),
      ),
    );
  }
}
