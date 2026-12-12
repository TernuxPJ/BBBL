/// Immutable real-time chat message model synced via BbblRoom SQLite DO.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.body,
    required this.timestamp,
    required this.readBy,
    this.imageData,
  });

  final String id;
  final String senderId;
  final String senderName;
  final String body;
  final String? imageData;
  final DateTime timestamp;
  final List<String> readBy;

  bool get hasImage => imageData != null && imageData!.isNotEmpty;
  bool get hasText => body.trim().isNotEmpty;

  bool isReadByOther(String myUserId) {
    return readBy.any((id) => id != myUserId);
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final rawReadBy = json['read_by'];
    final readByList = rawReadBy is List
        ? rawReadBy.map((e) => e.toString()).toList(growable: false)
        : <String>[];

    return ChatMessage(
      id: (json['id'] ?? '').toString(),
      senderId: (json['sender_id'] ?? '').toString(),
      senderName: (json['sender_name'] ?? 'Friend').toString(),
      body: (json['body'] ?? '').toString(),
      imageData: json['image_data'] is String && (json['image_data'] as String).isNotEmpty
          ? json['image_data'] as String
          : null,
      timestamp: DateTime.tryParse((json['timestamp'] ?? '').toString()) ?? DateTime.now().toUtc(),
      readBy: readByList,
    );
  }

  ChatMessage copyWith({
    List<String>? readBy,
  }) {
    return ChatMessage(
      id: id,
      senderId: senderId,
      senderName: senderName,
      body: body,
      imageData: imageData,
      timestamp: timestamp,
      readBy: readBy ?? this.readBy,
    );
  }
}
