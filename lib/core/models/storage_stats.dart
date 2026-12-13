import '../constants/protocol_constants.dart';

/// Real-time SQLite Durable Object storage telemetry returned by BbblRoom.
class StorageStats {
  const StorageStats({
    required this.usedBytes,
    required this.limitBytes,
    required this.remainingBytes,
    required this.usedPercent,
    required this.messageCount,
    required this.photoCount,
    this.voiceCount = 0,
    required this.scheduleCount,
    required this.peerCount,
    this.onlineSockets = 0,
    required this.maxUsers,
    this.roomCode = '',
    this.dbEngine = 'Cloudflare Durable Objects SQLite',
    this.updatedAt,
  });

  final int usedBytes;
  final int limitBytes;
  final int remainingBytes;
  final double usedPercent;
  final int messageCount;
  final int photoCount;
  final int voiceCount;
  final int scheduleCount;
  final int peerCount;
  final int onlineSockets;
  final int maxUsers;
  final String roomCode;
  final String dbEngine;
  final DateTime? updatedAt;

  static const StorageStats empty = StorageStats(
    usedBytes: 0,
    limitBytes: BbblConstants.sqliteFreeTierLimitBytes,
    remainingBytes: BbblConstants.sqliteFreeTierLimitBytes,
    usedPercent: 0,
    messageCount: 0,
    photoCount: 0,
    voiceCount: 0,
    scheduleCount: 0,
    peerCount: 0,
    onlineSockets: 0,
    maxUsers: BbblConstants.maxUsersPerRoom,
    roomCode: '',
    dbEngine: 'Cloudflare Durable Objects SQLite',
  );

  double get ratio => limitBytes <= 0 ? 0.0 : (usedBytes / limitBytes).clamp(0.0, 1.0);

  factory StorageStats.fromJson(Map<String, dynamic> json) {
    final limit = _toInt(json['limit_bytes'], BbblConstants.sqliteFreeTierLimitBytes);
    final used = _toInt(json['used_bytes'], 0);
    final remaining = _toInt(json['remaining_bytes'], (limit - used).clamp(0, limit));
    final percent = _toDouble(
      json['used_percent'],
      limit > 0 ? (used / limit) * 100.0 : 0.0,
    );

    return StorageStats(
      usedBytes: used,
      limitBytes: limit,
      remainingBytes: remaining,
      usedPercent: percent,
      messageCount: _toInt(json['message_count'], 0),
      photoCount: _toInt(json['photo_count'], 0),
      voiceCount: _toInt(json['voice_count'], 0),
      scheduleCount: _toInt(json['schedule_count'], 0),
      peerCount: _toInt(json['peer_count'], 0),
      onlineSockets: _toInt(json['online_sockets'], 0),
      maxUsers: _toInt(json['max_users'], BbblConstants.maxUsersPerRoom),
      roomCode: (json['room_code'] ?? '').toString().trim(),
      dbEngine: (json['db_engine'] ?? 'Cloudflare Durable Objects SQLite').toString(),
      updatedAt: DateTime.tryParse((json['updated_at'] ?? '').toString()),
    );
  }

  static int _toInt(dynamic v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? fallback;
  }

  static double _toDouble(dynamic v, double fallback) {
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? fallback;
  }
}
