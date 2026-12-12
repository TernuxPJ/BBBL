/// Status of a synced schedule / shared reminder.
enum ScheduleStatus {
  pending('pending', 'Pending'),
  accepted('accepted', 'Accepted'),
  declined('declined', 'Declined'),
  snoozed('snoozed', 'Snoozed'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled');

  const ScheduleStatus(this.wire, this.label);
  final String wire;
  final String label;

  static ScheduleStatus fromWire(String? value) {
    final normalized = (value ?? '').trim().toLowerCase();
    for (final s in ScheduleStatus.values) {
      if (s.wire == normalized) return s;
    }
    return ScheduleStatus.pending;
  }
}

/// Immutable synced schedule / shared plan model.
class SyncedSchedule {
  const SyncedSchedule({
    required this.id,
    required this.title,
    required this.note,
    required this.scheduledFor,
    required this.createdBy,
    required this.createdByName,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String note;
  final DateTime scheduledFor;
  final String createdBy;
  final String createdByName;
  final ScheduleStatus status;
  final DateTime createdAt;

  bool get isActive =>
      status == ScheduleStatus.pending ||
      status == ScheduleStatus.accepted ||
      status == ScheduleStatus.snoozed;

  bool get isDue => isActive && !scheduledFor.isAfter(DateTime.now().toUtc());

  factory SyncedSchedule.fromJson(Map<String, dynamic> json) {
    return SyncedSchedule(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      note: (json['note'] ?? '').toString(),
      scheduledFor:
          DateTime.tryParse((json['scheduled_for'] ?? '').toString()) ?? DateTime.now().toUtc(),
      createdBy: (json['created_by'] ?? '').toString(),
      createdByName: (json['created_by_name'] ?? 'Friend').toString(),
      status: ScheduleStatus.fromWire(json['status']?.toString()),
      createdAt:
          DateTime.tryParse((json['created_at'] ?? '').toString()) ?? DateTime.now().toUtc(),
    );
  }
}
