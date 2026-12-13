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

/// Shared Tasks & Live End-Time Countdowns modal.
/// Simple flow: create a task -> immediately active on both devices -> shows live end countdown.
/// Only the creator can delete a task.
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

  void _createTask() {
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

  double _taskProgress(SyncedSchedule s) {
    final totalMs = s.scheduledFor.toUtc().difference(s.createdAt.toUtc()).inMilliseconds;
    if (totalMs <= 0) return 1.0;
    final elapsedMs = DateTime.now().toUtc().difference(s.createdAt.toUtc()).inMilliseconds;
    return (elapsedMs / totalMs).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final schedules = widget.controller.schedules;
    final myId = widget.controller.settings.userId;
    final previewTarget = _resolveTargetUtc();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: SizedBox(
        width: 600,
        height: 650,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: BbblColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BbblColors.border),
                    ),
                    child: const Center(
                      child: BbblIcon('schedule', size: 18, color: BbblColors.textPrimary),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Shared Tasks & Timers',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: BbblColors.textPrimary,
                        ),
                      ),
                      Text(
                        'Live end-time countdowns synced for both of you • Only creator can delete',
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

            // Create Task Card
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
                        hintText: 'Task title (e.g. Valorant ranked, Watch movie, Study)...',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _createTask(),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _noteCtrl,
                      style: const TextStyle(fontSize: 12.5, color: BbblColors.textPrimary),
                      decoration: const InputDecoration(
                        hintText: 'Optional note...',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _createTask(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text(
                          'Ends in:',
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
                          onTap: _createTask,
                          label: 'Add Task',
                          iconName: 'plus',
                          isPrimary: true,
                          compact: true,
                        ),
                      ],
                    ),

                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: _useCustomTime
                          ? Container(
                              margin: const EdgeInsets.only(top: 12),
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: BbblColors.surfaceElevated,
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(color: BbblColors.border),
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
                                          onChanged: (_) =>
                                              setState(() => _customExactLocal = null),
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
                                          onChanged: (_) =>
                                              setState(() => _customExactLocal = null),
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
                                            : 'Pick Time',
                                        color: BbblColors.textPrimary,
                                        onTap: _pickExactTime,
                                      ),
                                      const SizedBox(width: 6),
                                      _AnimatedMiniPill(
                                        label: 'Date',
                                        color: BbblColors.textSecondary,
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
                                        color: BbblColors.textSecondary,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Ends: ${BbblFormatters.formatScheduleDateTime(previewTarget)} • ${BbblFormatters.formatEndsIn(previewTarget)}',
                                        style: BbblTheme.monoStyle(
                                          fontSize: 11,
                                          color: BbblColors.textPrimary,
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

            // Tasks List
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
                            'No active tasks yet.',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: BbblColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Create a task above to start a shared live countdown.',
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
                        final isCreator = s.createdBy == myId;
                        final ended = !s.scheduledFor.toUtc().isAfter(DateTime.now().toUtc());
                        final endsInText = BbblFormatters.formatEndsIn(s.scheduledFor);
                        final endClockText = BbblFormatters.formatScheduleDateTime(s.scheduledFor);
                        final progress = _taskProgress(s);
                        final badgeColor = ended ? BbblColors.warning : BbblColors.online;

                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: BbblColors.bg,
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(
                              color: ended
                                  ? BbblColors.warning.withValues(alpha: 0.55)
                                  : BbblColors.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                                          fontWeight: FontWeight.w700,
                                          color: BbblColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: badgeColor.withValues(alpha: 0.45),
                                      ),
                                    ),
                                    child: Text(
                                      endsInText,
                                      style: BbblTheme.monoStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: badgeColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (s.note.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Directionality(
                                  textDirection: TextDirectionHelper.detectDirection(s.note),
                                  child: Text(
                                    s.note,
                                    style: TextDirectionHelper.adaptiveStyle(
                                      s.note,
                                      fontSize: 12.2,
                                      color: BbblColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: progress.clamp(0.02, 1.0),
                                  minHeight: 4,
                                  backgroundColor: BbblColors.surfaceElevated,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    ended ? BbblColors.warning : BbblColors.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  const BbblIcon(
                                    'clock',
                                    size: 13,
                                    color: BbblColors.textSecondary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    ended ? 'Ended at $endClockText' : 'Ends $endClockText',
                                    style: BbblTheme.monoStyle(
                                      fontSize: 11.2,
                                      color: ended
                                          ? BbblColors.warning
                                          : BbblColors.textSecondary,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    isCreator ? 'Created by You' : 'Created by ${s.createdByName}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: BbblColors.textMuted,
                                    ),
                                  ),
                                  if (isCreator) ...[
                                    const SizedBox(width: 10),
                                    _AnimatedMiniPill(
                                      label: 'Delete',
                                      color: BbblColors.danger,
                                      onTap: () => widget.controller.cancelSchedule(s.id),
                                    ),
                                  ],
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
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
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
                    ? BbblColors.primary
                    : (_hovered ? BbblColors.textSecondary : BbblColors.border),
                width: selected ? 1.2 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  const BbblIcon('check', size: 12, color: BbblColors.bg),
                  const SizedBox(width: 5),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 11.8,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected
                        ? BbblColors.bg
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
          scale: _pressed ? 0.94 : (_hovered ? 1.03 : 1.0),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: _hovered ? 0.20 : 0.11),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: widget.color.withValues(alpha: _hovered ? 0.72 : 0.38),
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 11.3,
                fontWeight: FontWeight.w600,
                color: widget.color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
