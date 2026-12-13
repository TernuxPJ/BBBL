/// Real-time presence status enum shared with BbblRoom Durable Object.
enum PresenceStatus {
  online('online', 'Online'),
  gaming('gaming', 'In Game'),
  idle('idle', 'Idle'),
  afk('afk', 'AFK'),
  busy('busy', 'Busy'),
  out('out', 'Out'),
  offline('offline', 'Offline');

  const PresenceStatus(this.wire, this.label);
  final String wire;
  final String label;

  static PresenceStatus fromWire(String? value) {
    final normalized = (value ?? '').trim().toLowerCase();
    for (final s in PresenceStatus.values) {
      if (s.wire == normalized) return s;
    }
    return PresenceStatus.online;
  }
}

/// Immutable presence record for a room peer (self or friend).
class UserPresence {
  const UserPresence({
    required this.userId,
    required this.displayName,
    required this.status,
    required this.location,
    required this.customNote,
    required this.lastSeen,
    this.avatarData,
    this.returnAt,
    this.updatedViaVoice = false,
  });

  final String userId;
  final String displayName;
  final PresenceStatus status;
  final String location;
  final String customNote;
  final String? avatarData;
  final DateTime? returnAt;
  final DateTime lastSeen;
  final bool updatedViaVoice;

  bool get isOnline => status != PresenceStatus.offline;

  factory UserPresence.fromJson(Map<String, dynamic> json) {
    var status = PresenceStatus.fromWire(json['status']?.toString());
    var location = (json['location'] ?? 'At Desk').toString().trim();
    var customNote = (json['custom_note'] ?? '').toString().trim();

    final noteLower = customNote.toLowerCase();
    final isFalsePositiveGame = noteLower.contains('last man standing');
    if (isFalsePositiveGame) {
      customNote = '';
      if (location.toLowerCase() == 'in game') {
        location = 'At Desk';
      }
      if (status == PresenceStatus.gaming) {
        status = PresenceStatus.online;
      }
    }

    // An offline peer can never be actively "In Game" or "Playing ...".
    if (status == PresenceStatus.offline) {
      if (location.toLowerCase() == 'in game' || location.isEmpty) {
        location = 'Offline';
      }
      if (noteLower.startsWith('playing ') || isFalsePositiveGame) {
        customNote = '';
      }
    }

    return UserPresence(
      userId: (json['user_id'] ?? '').toString(),
      displayName: (json['display_name'] ?? 'Friend').toString(),
      status: status,
      location: location.isEmpty ? 'At Desk' : location,
      customNote: customNote,
      avatarData: json['avatar_data'] is String && (json['avatar_data'] as String).isNotEmpty
          ? json['avatar_data'] as String
          : null,
      returnAt: _parseDate(json['return_at']),
      lastSeen: _parseDate(json['last_seen']) ?? DateTime.now().toUtc(),
      updatedViaVoice: json['updated_via_voice'] == true || json['updated_via_voice'] == 1,
    );
  }

  UserPresence copyWith({
    String? displayName,
    PresenceStatus? status,
    String? location,
    String? customNote,
    String? avatarData,
    bool clearAvatar = false,
    DateTime? returnAt,
    bool clearReturnAt = false,
    DateTime? lastSeen,
    bool? updatedViaVoice,
  }) {
    return UserPresence(
      userId: userId,
      displayName: displayName ?? this.displayName,
      status: status ?? this.status,
      location: location ?? this.location,
      customNote: customNote ?? this.customNote,
      avatarData: clearAvatar ? null : (avatarData ?? this.avatarData),
      returnAt: clearReturnAt ? null : (returnAt ?? this.returnAt),
      lastSeen: lastSeen ?? this.lastSeen,
      updatedViaVoice: updatedViaVoice ?? this.updatedViaVoice,
    );
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    return DateTime.tryParse(str);
  }
}
