import 'dart:convert';
import 'dart:typed_data';
import '../constants/protocol_constants.dart';

/// Media category for optimistic uploads and live transfer indicators.
enum MediaTransferKind { voice, image, file }

/// Lifecycle state for an outgoing upload or incoming media download.
enum MediaTransferStatus { uploading, downloading, completed, failed, cancelled }

/// Optimistic outgoing media message shown in the chat timeline while uploading.
class PendingMediaUpload {
  const PendingMediaUpload({
    required this.clientId,
    required this.kind,
    required this.senderId,
    required this.senderName,
    required this.timestamp,
    required this.fileName,
    required this.mimeType,
    required this.totalBytes,
    required this.transferredBytes,
    required this.status,
    required this.body,
    required this.rawBytes,
    this.previewBytes,
    this.caption = '',
    this.durationSeconds = 0,
    this.waveform = const <double>[],
    this.replyToId,
    this.replyToSender,
    this.replyToBody,
    this.errorMessage,
  });

  final String clientId;
  final MediaTransferKind kind;
  final String senderId;
  final String senderName;
  final DateTime timestamp;
  final String fileName;
  final String mimeType;
  final int totalBytes;
  final int transferredBytes;
  final MediaTransferStatus status;
  final String body;
  final Uint8List rawBytes;
  final Uint8List? previewBytes;
  final String caption;
  final int durationSeconds;
  final List<double> waveform;
  final String? replyToId;
  final String? replyToSender;
  final String? replyToBody;
  final String? errorMessage;

  double get progress =>
      totalBytes <= 0 ? 0.0 : (transferredBytes / totalBytes).clamp(0.0, 1.0);

  int get percent => (progress * 100).round().clamp(0, 100);

  PendingMediaUpload copyWith({
    int? transferredBytes,
    int? totalBytes,
    MediaTransferStatus? status,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PendingMediaUpload(
      clientId: clientId,
      kind: kind,
      senderId: senderId,
      senderName: senderName,
      timestamp: timestamp,
      fileName: fileName,
      mimeType: mimeType,
      totalBytes: totalBytes ?? this.totalBytes,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      status: status ?? this.status,
      body: body,
      rawBytes: rawBytes,
      previewBytes: previewBytes,
      caption: caption,
      durationSeconds: durationSeconds,
      waveform: waveform,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToBody: replyToBody,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Live download progress and local cached path for an incoming media item.
class MediaDownloadState {
  const MediaDownloadState({
    required this.messageId,
    required this.status,
    required this.transferredBytes,
    required this.totalBytes,
    this.localPath,
    this.bytes,
    this.errorMessage,
  });

  final String messageId;
  final MediaTransferStatus status;
  final int transferredBytes;
  final int totalBytes;
  final String? localPath;
  final Uint8List? bytes;
  final String? errorMessage;

  double get progress =>
      totalBytes <= 0 ? 0.0 : (transferredBytes / totalBytes).clamp(0.0, 1.0);

  int get percent => (progress * 100).round().clamp(0, 100);

  MediaDownloadState copyWith({
    MediaTransferStatus? status,
    int? transferredBytes,
    int? totalBytes,
    String? localPath,
    Uint8List? bytes,
    String? errorMessage,
  }) {
    return MediaDownloadState(
      messageId: messageId,
      status: status ?? this.status,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      localPath: localPath ?? this.localPath,
      bytes: bytes ?? this.bytes,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// Immutable real-time chat message model synced via BbblRoom SQLite DO.
/// Supports text, compressed photos (`data:image/...` or `__bbbl_media__:<id>`),
/// voice notes (`data:audio/wav;base64,...` or `__bbbl_media__:<id>`),
/// file attachments (`__bbbl_file__:...`), edits, replies, reactions, and pinning.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.body,
    required this.timestamp,
    required this.readBy,
    this.imageData,
    this.editedAt,
    this.replyToId,
    this.replyToSender,
    this.replyToBody,
    this.reactions = const <String, List<String>>{},
    this.pinned = false,
  });

  static const String voiceMetaPrefix = '__bbbl_voice__:';
  static const String fileMetaPrefix = '__bbbl_file__:';

  final String id;
  final String senderId;
  final String senderName;
  final String body;
  final String? imageData;
  final DateTime timestamp;
  final List<String> readBy;
  final DateTime? editedAt;
  final String? replyToId;
  final String? replyToSender;
  final String? replyToBody;
  final Map<String, List<String>> reactions;
  final bool pinned;

  bool get isEdited => editedAt != null;

  bool get hasReply => replyToId != null && replyToId!.isNotEmpty;

  bool get isMediaRef =>
      imageData != null && imageData!.startsWith(BbblConstants.mediaRefPrefix);

  String? get mediaId => isMediaRef
      ? imageData!.substring(BbblConstants.mediaRefPrefix.length).trim()
      : null;

  bool get hasAudio =>
      (imageData != null && imageData!.startsWith('data:audio/')) ||
      (body.startsWith(voiceMetaPrefix) &&
          imageData != null &&
          imageData!.isNotEmpty);

  bool get hasFile =>
      body.startsWith(fileMetaPrefix) &&
      imageData != null &&
      imageData!.isNotEmpty;

  bool get hasImage =>
      imageData != null && imageData!.isNotEmpty && !hasAudio && !hasFile;

  bool get hasText =>
      body.trim().isNotEmpty &&
      !body.startsWith(voiceMetaPrefix) &&
      !body.startsWith(fileMetaPrefix);

  Map<String, dynamic> get _fileMeta {
    if (!body.startsWith(fileMetaPrefix)) return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(body.substring(fileMetaPrefix.length));
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return const <String, dynamic>{};
  }

  String get fileName {
    final n = (_fileMeta['name'] ?? '').toString().trim();
    return n.isNotEmpty ? n : 'attachment.bin';
  }

  int get fileSizeBytes {
    final s = _fileMeta['size'];
    if (s is int) return s;
    if (s is num) return s.toInt();
    return int.tryParse(s?.toString() ?? '') ?? 0;
  }

  String get fileMime {
    final m = (_fileMeta['mime'] ?? '').toString().trim();
    return m.isNotEmpty ? m : 'application/octet-stream';
  }

  String get fileCaption => (_fileMeta['caption'] ?? '').toString().trim();

  String get fileExtension {
    final name = fileName;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot >= name.length - 1) return 'FILE';
    final ext = name.substring(dot + 1).toUpperCase();
    return ext.length > 5 ? ext.substring(0, 5) : ext;
  }

  static String encodeFileMeta({
    required String name,
    required int sizeBytes,
    String mime = 'application/octet-stream',
    String caption = '',
  }) {
    final map = <String, dynamic>{
      'name': name,
      'size': sizeBytes,
      'mime': mime,
    };
    if (caption.trim().isNotEmpty) {
      map['caption'] = caption.trim();
    }
    return '$fileMetaPrefix${jsonEncode(map)}';
  }

  static String formatDurationClock(int seconds) {
    final clamped = seconds.clamp(0, 3599);
    final mins = clamped ~/ 60;
    final secs = (clamped % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String get previewText {
    if (hasAudio) {
      return 'Voice message (${formatDurationClock(audioDurationSeconds)})';
    }
    if (hasFile) return 'File: $fileName';
    if (hasText) return body;
    if (hasImage) return 'Photo';
    return '';
  }

  int get audioDurationSeconds {
    if (!body.startsWith(voiceMetaPrefix)) return 1;
    final rest = body.substring(voiceMetaPrefix.length);
    final parts = rest.split('|');
    return (int.tryParse(parts.first) ?? 1).clamp(1, 600);
  }

  List<double> get audioWaveform {
    if (!body.startsWith(voiceMetaPrefix)) {
      return const [0.3, 0.5, 0.7, 0.4, 0.8, 0.6, 0.5, 0.7, 0.4, 0.6, 0.5, 0.3];
    }
    final rest = body.substring(voiceMetaPrefix.length);
    final parts = rest.split('|');
    if (parts.length < 2 || parts[1].isEmpty) {
      return const [0.3, 0.5, 0.7, 0.4, 0.8, 0.6, 0.5, 0.7, 0.4, 0.6, 0.5, 0.3];
    }
    final bars = parts[1]
        .split(',')
        .map((s) => ((int.tryParse(s) ?? 30).clamp(10, 100)) / 100.0)
        .toList(growable: false);
    return bars.isEmpty
        ? const [0.3, 0.5, 0.7, 0.4, 0.8, 0.6, 0.5, 0.7, 0.4, 0.6, 0.5, 0.3]
        : bars;
  }

  static String encodeVoiceMeta(int durationSeconds, List<double> waveform) {
    final ints = waveform
        .map((v) => (v.clamp(0.1, 1.0) * 100).round())
        .join(',');
    return '$voiceMetaPrefix${durationSeconds.clamp(1, 600)}|$ints';
  }

  bool isReadByOther(String myUserId) {
    return readBy.any((id) => id != myUserId);
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final rawReadBy = json['read_by'];
    final readByList = rawReadBy is List
        ? rawReadBy.map((e) => e.toString()).toList(growable: false)
        : <String>[];

    final parsedReactions = <String, List<String>>{};
    final rawReactions = json['reactions'];
    if (rawReactions is Map) {
      rawReactions.forEach((k, v) {
        if (v is List) {
          final users = v
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList();
          if (users.isNotEmpty) {
            parsedReactions[k.toString()] = users;
          }
        }
      });
    }

    return ChatMessage(
      id: (json['id'] ?? '').toString(),
      senderId: (json['sender_id'] ?? '').toString(),
      senderName: (json['sender_name'] ?? 'Friend').toString(),
      body: (json['body'] ?? '').toString(),
      imageData: json['image_data'] is String &&
              (json['image_data'] as String).isNotEmpty
          ? json['image_data'] as String
          : null,
      timestamp: DateTime.tryParse((json['timestamp'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      readBy: readByList,
      editedAt: json['edited_at'] is String &&
              (json['edited_at'] as String).isNotEmpty
          ? DateTime.tryParse(json['edited_at'] as String)
          : null,
      replyToId: json['reply_to_id'] is String &&
              (json['reply_to_id'] as String).isNotEmpty
          ? json['reply_to_id'] as String
          : null,
      replyToSender: json['reply_to_sender'] is String &&
              (json['reply_to_sender'] as String).isNotEmpty
          ? json['reply_to_sender'] as String
          : null,
      replyToBody: json['reply_to_body'] is String &&
              (json['reply_to_body'] as String).isNotEmpty
          ? json['reply_to_body'] as String
          : null,
      reactions: parsedReactions,
      pinned: json['pinned'] == true || json['pinned'] == 1,
    );
  }

  ChatMessage copyWith({
    String? body,
    String? imageData,
    List<String>? readBy,
    DateTime? editedAt,
    Map<String, List<String>>? reactions,
    bool? pinned,
  }) {
    return ChatMessage(
      id: id,
      senderId: senderId,
      senderName: senderName,
      body: body ?? this.body,
      imageData: imageData ?? this.imageData,
      timestamp: timestamp,
      readBy: readBy ?? this.readBy,
      editedAt: editedAt ?? this.editedAt,
      replyToId: replyToId,
      replyToSender: replyToSender,
      replyToBody: replyToBody,
      reactions: reactions ?? this.reactions,
      pinned: pinned ?? this.pinned,
    );
  }
}
