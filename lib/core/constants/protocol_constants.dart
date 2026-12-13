import 'app_version.dart';

/// Protocol constants, limits, and default configuration values for BBBL.
class BbblConstants {
  BbblConstants._();

  static const String appName = 'BBBL';
  static const String appVersion = BbblVersion.version;
  static const String defaultRoomCode = 'BBBL-01';
  static const String defaultWorkerName = 'bbbl-relay';
  static const int maxUsersPerRoom = 2;
  static const int roomFullCloseCode = 4003;
  static const int maxHistoryMessages = 500;
  static const int sqliteFreeTierLimitBytes = 5 * 1024 * 1024 * 1024; // 5 GB

  // Media transfer limits (v1.3.0 chunked relay protocol)
  static const String mediaRefPrefix = '__bbbl_media__:';
  static const int maxMediaUploadBytes = 10 * 1024 * 1024; // 10 MB
  static const int maxInlineLegacyBytes = 650 * 1024; // 650 KB fallback for older relays
  static const int mediaChunkRawBytes = 48 * 1024; // 48 KB raw -> ~64 KB base64 per WS frame

  static const Duration heartbeatInterval = Duration(seconds: 25);
  static const Duration gamePollInterval = Duration(seconds: 10);
  static const Duration gamePollIdleInterval = Duration(seconds: 30);
  static const Duration scheduleCheckInterval = Duration(seconds: 15);
  static const Duration typingDebounce = Duration(seconds: 3);
  static const Duration autoIdleDefault = Duration(minutes: 10);

  // Client -> Server packet types
  static const String pktJoin = 'join';
  static const String pktSendMessage = 'send_message';
  static const String pktEditMessage = 'edit_message';
  static const String pktDeleteMessage = 'delete_message';
  static const String pktReactMessage = 'react_message';
  static const String pktPinMessage = 'pin_message';
  static const String pktMarkRead = 'mark_read';
  static const String pktTyping = 'typing';
  static const String pktUpdatePresence = 'update_presence';
  static const String pktCreateSchedule = 'create_schedule';
  static const String pktRespondSchedule = 'respond_schedule';
  static const String pktCancelSchedule = 'cancel_schedule';
  static const String pktNudge = 'nudge';
  static const String pktHeartbeat = 'heartbeat';
  static const String pktClearHistory = 'clear_history';
  static const String pktMediaUploadStart = 'media_upload_start';
  static const String pktMediaUploadChunk = 'media_upload_chunk';
  static const String pktMediaUploadFinish = 'media_upload_finish';
  static const String pktMediaUploadCancel = 'media_upload_cancel';

  // Server -> Client packet types
  static const String srvRoomSnapshot = 'room_snapshot';
  static const String srvMessagesBatch = 'messages_batch';
  static const String srvPresenceChanged = 'presence_changed';
  static const String srvMessageReceived = 'message_received';
  static const String srvMessageUpdated = 'message_updated';
  static const String srvMessageDeleted = 'message_deleted';
  static const String srvMessagesRead = 'messages_read';
  static const String srvPeerTyping = 'peer_typing';
  static const String srvScheduleUpserted = 'schedule_upserted';
  static const String srvScheduleRemoved = 'schedule_removed';
  static const String srvNudgeReceived = 'nudge_received';
  static const String srvHeartbeatAck = 'heartbeat_ack';
  static const String srvRoomFull = 'room_full';
  static const String srvHistoryCleared = 'history_cleared';
  static const String srvMediaUploadReady = 'media_upload_ready';
  static const String srvMediaChunkAck = 'media_chunk_ack';
  static const String srvMediaUploadError = 'media_upload_error';
  static const String srvError = 'error';

  static const List<String> quickLocations = <String>[
    'At Desk',
    'In Game',
    'Kitchen',
    'Away',
    'Outside',
    'In Bed',
    'Working',
    'Studying',
  ];

  static const List<String> quickNudges = <String>[
    'Hey! Are you around?',
    'Jump in voice / game?',
    'Check your chat!',
    'Quick question for you',
  ];

  static const List<String> quickReactions = <String>[
    '👍',
    '❤️',
    '😂',
    '🔥',
    '😮',
    '😢',
  ];
}
