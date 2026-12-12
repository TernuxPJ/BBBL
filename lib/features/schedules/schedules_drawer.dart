import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  final TextEditingController _customHoursCtrl = TextEditingController(text: '0');
  final TextEditingController _customMinutesCtrl = TextEditingController(text: '45');

  int _selectedOffsetMinutes = 30;
  bool _useCustomTime = false;
  DateTime? _customExactLocal;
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
    _customHoursCtrl.dispose();
    _customMinutesCtrl.dispose();
    super.dispose();
  }

  DateTime _resolveTargetUtc() {
    final now = DateTime.now();
    if (!_useCustomTime) {
      return now.toUtc().add(Duration(minutes: _selectedOffsetMinutes));
    }
    if (_customExactLocal != null) {
      var chosen = _customExactLocal!;
      if (!chosen.isAfter(now)) {
        chosen = chosen.add(const Duration(days: 1));
      }
      return chosen.toUtc();
    }
    final h = (int.tryParse(_customHoursCtrl.text.trim()) ?? 0).clamp(0, 720);
    final m = (int.tryParse(_customMinutesCtrl.text.trim()) ?? 0).clamp(0, 59);
    final totalMins = (h * 60 + m).clamp(1, 43200);
    return now.toUtc().add(Duration(minutes: totalMins));
  }

  Future<void> _pickExactTime() async {
    final now = DateTime.now();
    final initial = _customExactLocal ?? now.add(const Duration(minutes: 45));
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (pickedTime == null || !mounted) return;
    var dt = DateTime(
      initial.year,
      initial.month,
      initial.day,
      pickedTime.hour,
      pickedTime.minute,
    );
    if (!dt.isAfter(now)) {
      dt = dt.add(const Duration(days: 1));
    }
    setState(() {
      _useCustomTime = true;
      _customExactLocal = dt;
    });
  }

  Future<void> _pickExactDate() async {
    final now = DateTime.now();
    final initial = _customExactLocal ?? now.add(const Duration(hours: 1));
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (pickedDate == null || !mounted) return;
    final dt = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      initial.hour,
      initial.minute,
    );
    setState(() {
      _useCustomTime = true;
      _customExactLocal = dt;
    });
  }

  void _createPlan() {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;
    final target = _resolveTargetUtc();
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
    final previewTarget = _resolveTargetUtc();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: SizedBox(
        width: 580,
        height: 640,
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
                              selected: !_useCustomTime && _selectedOffsetMinutes == mins,
                              onTap: () => setState(() {
                                _useCustomTime = false;
                                _selectedOffsetMinutes = mins;
                              }),
                            ),
                          ),
                        _AnimatedTimeChip(
                          label: 'Custom',
                          selected: _useCustomTime,
                          onTap: () => setState(() => _useCustomTime = true),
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

                    // Smooth expandable custom time controls (Hours/Minutes OR Exact Clock Time)
                    AnimatedSize(
                      duration: const Duration(milliseconds: 210),
                      curve: Curves.easeOutCubic,
                      child: _useCustomTime
                          ? Container(
                              margin: const EdgeInsets.only(top: 11),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: BbblColors.surfaceElevated.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(
                                  color: BbblColors.primaryBright.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SizedBox(
                                        width: 68,
                                        child: TextField(
                                          controller: _customHoursCtrl,
                                          keyboardType: TextInputType.number,
                                          inputFormatters: [
                                            FilteringTextInputFormatter.digitsOnly,
                                          ],
                                          style: BbblTheme.monoStyle(
                                            fontSize: 12.5,
                                            color: BbblColors.textPrimary,
                                          ),
                                          decoration: const InputDecoration(
                                            labelText: 'Hours',
                                            isDense: true,
                                            contentPadding: EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 8,
                                            ),
                                          ),
                                          onChanged: (_) => setState(() => _customExactLocal = null),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 72,
                                        child: TextField(
                                          controller: _customMinutesCtrl,
                                          keyboardType: TextInputType.number,
                                          inputFormatters: [
                                            FilteringTextInputFormatter.digitsOnly,
                                          ],
                                          style: BbblTheme.monoStyle(
                                            fontSize: 12.5,
                                            color: BbblColors.textPrimary,
                                          ),
                                          decoration: const InputDecoration(
                                            labelText: 'Mins',
                                            isDense: true,
                                            contentPadding: EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 8,
                                            ),
                                          ),
                                          onChanged: (_) => setState(() => _customExactLocal = null),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      const Text(
                                        'or',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: BbblColors.textMuted,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      _AnimatedMiniPill(
                                        label: _customExactLocal != null
                                            ? 'Clock: ${BbblFormatters.formatMessageTime(_customExactLocal!.toUtc())}'
                                            : 'Pick Clock Time',
                                        color: BbblColors.accentCyan,
                                        onTap: _pickExactTime,
                                      ),
                                      const SizedBox(width: 6),
                                      _AnimatedMiniPill(
                                        label: 'Date',
                                        color: BbblColors.primaryBright,
                                        onTap: _pickExactDate,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      const BbblIcon(
                                        'clock',
                                        size: 12,
                                        color: BbblColors.accentCyan,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Target: ${BbblFormatters.formatScheduleDateTime(previewTarget)} (${BbblFormatters.formatCountdown(previewTarget)})',
                                        style: BbblTheme.monoStyle(
                                          fontSize: 11,
                                          color: BbblColors.accentCyan,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(),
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
              horizontal: selected ? 10 : 11,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? BbblColors.primary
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
                    fontSize: 11.8,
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
