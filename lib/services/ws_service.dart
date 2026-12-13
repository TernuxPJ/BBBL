import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../core/constants/protocol_constants.dart';
import '../core/models/chat_message.dart';
import '../core/models/proxy_config.dart';
import '../core/models/storage_stats.dart';
import '../core/models/synced_schedule.dart';
import '../core/models/user_presence.dart';
import 'proxy_service.dart';

enum WsConnectionState {
  disconnected,
  connecting,
  connected,
  roomFull,
  error,
}

class RoomFullEvent {
  const RoomFullEvent({
    required this.roomCode,
    required this.maxUsers,
    required this.message,
  });

  final String roomCode;
  final int maxUsers;
  final String message;
}

class NudgeEvent {
  const NudgeEvent({
    required this.fromUserId,
    required this.fromName,
    required this.reason,
    required this.timestamp,
  });

  final String fromUserId;
  final String fromName;
  final String reason;
  final DateTime timestamp;
}

class TypingEvent {
  const TypingEvent({
    required this.userId,
    required this.displayName,
    required this.isTyping,
  });

  final String userId;
  final String displayName;
  final bool isTyping;
}

class RoomSnapshotEvent {
  const RoomSnapshotEvent({
    required this.roomCode,
    required this.peers,
    required this.messages,
    required this.schedules,
    required this.storageStats,
  });

  final String roomCode;
  final List<UserPresence> peers;
  final List<ChatMessage> messages;
  final List<SyncedSchedule> schedules;
  final StorageStats storageStats;
}

/// Real-time WebSocket client for BBBL's Cloudflare Durable Objects relay.
/// Supports direct WSS, Windows system proxy, and custom SOCKS5 / HTTP / WEB proxy tunneling
/// with Auto-switch failover, heartbeat keep-alive, and full messenger actions (edit/delete/react/pin/reply).
class WsService {
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;

  String _relayUrl = '';
  String _roomCode = BbblConstants.defaultRoomCode;
  String _userId = '';
  String _displayName = 'Player';
  String? _avatarData;
  ProxySettings _proxySettings = const ProxySettings();
  ProxyEntry? _activeUsedProxy;
  ProxyEntry? get activeUsedProxy => _activeUsedProxy;

  bool _manualDisconnect = false;
  bool _blockedByRoomFull = false;
  int _reconnectAttempts = 0;
  int _connectEpoch = 0;
  DateTime _lastRxAt = DateTime.now();

  WsConnectionState _state = WsConnectionState.disconnected;
  WsConnectionState get state => _state;

  final _stateController = StreamController<WsConnectionState>.broadcast();
  final _snapshotController = StreamController<RoomSnapshotEvent>.broadcast();
  final _messagesBatchController = StreamController<List<ChatMessage>>.broadcast();
  final _presenceController = StreamController<UserPresence>.broadcast();
  final _messageController = StreamController<ChatMessage>.broadcast();
  final _messageUpdatedController = StreamController<ChatMessage>.broadcast();
  final _messageDeletedController = StreamController<String>.broadcast();
  final _messagesReadController = StreamController<({String readerId, List<String> ids})>.broadcast();
  final _typingController = StreamController<TypingEvent>.broadcast();
  final _scheduleUpsertController = StreamController<SyncedSchedule>.broadcast();
  final _scheduleRemoveController = StreamController<String>.broadcast();
  final _nudgeController = StreamController<NudgeEvent>.broadcast();
  final _storageStatsController = StreamController<StorageStats>.broadcast();
  final _roomFullController = StreamController<RoomFullEvent>.broadcast();
  final _historyClearedController = StreamController<StorageStats>.broadcast();
  final _errorController = StreamController<String>.broadcast();

  Stream<WsConnectionState> get stateStream => _stateController.stream;
  Stream<RoomSnapshotEvent> get snapshotStream => _snapshotController.stream;
  Stream<List<ChatMessage>> get messagesBatchStream => _messagesBatchController.stream;
  Stream<UserPresence> get presenceStream => _presenceController.stream;
  Stream<ChatMessage> get messageStream => _messageController.stream;
  Stream<ChatMessage> get messageUpdatedStream => _messageUpdatedController.stream;
  Stream<String> get messageDeletedStream => _messageDeletedController.stream;
  Stream<({String readerId, List<String> ids})> get messagesReadStream =>
      _messagesReadController.stream;
  Stream<TypingEvent> get typingStream => _typingController.stream;
  Stream<SyncedSchedule> get scheduleUpsertStream => _scheduleUpsertController.stream;
  Stream<String> get scheduleRemoveStream => _scheduleRemoveController.stream;
  Stream<NudgeEvent> get nudgeStream => _nudgeController.stream;
  Stream<StorageStats> get storageStatsStream => _storageStatsController.stream;
  Stream<RoomFullEvent> get roomFullStream => _roomFullController.stream;
  Stream<StorageStats> get historyClearedStream => _historyClearedController.stream;
  Stream<String> get errorStream => _errorController.stream;

  void _setState(WsConnectionState next) {
    if (_state == next) return;
    _state = next;
    _stateController.add(next);
  }

  static Uri? buildWebSocketUri(String rawUrl, String roomCode) {
    var trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('https://')) {
      trimmed = 'wss://${trimmed.substring(8)}';
    } else if (trimmed.startsWith('http://')) {
      trimmed = 'ws://${trimmed.substring(7)}';
    } else if (!trimmed.startsWith('ws://') && !trimmed.startsWith('wss://')) {
      trimmed = 'wss://$trimmed';
    }

    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.host.isEmpty) return null;

    var path = parsed.path;
    if (path.isEmpty || path == '/') {
      path = '/ws';
    } else if (!path.endsWith('/ws')) {
      path = path.endsWith('/') ? '${path}ws' : '$path/ws';
    }

    final params = Map<String, String>.from(parsed.queryParameters);
    params['room'] = roomCode.trim().toUpperCase();

    return parsed.replace(path: path, queryParameters: params);
  }

  Future<void> connect({
    required String relayUrl,
    required String roomCode,
    required String userId,
    required String displayName,
    String? avatarData,
    ProxySettings proxySettings = const ProxySettings(),
  }) async {
    _relayUrl = relayUrl.trim();
    _roomCode = roomCode.trim().toUpperCase();
    _userId = userId;
    _displayName = displayName.trim().isEmpty ? 'Player' : displayName.trim();
    _avatarData = avatarData;
    _proxySettings = proxySettings;
    _manualDisconnect = false;
    _blockedByRoomFull = false;
    _reconnectAttempts = 0;

    await _openSocket();
  }

  Future<void> disconnect() async {
    _connectEpoch++;
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    await _closeSocket();
    _setState(WsConnectionState.disconnected);
  }

  Future<void> _closeSocket() async {
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
  }

  Future<void> _openSocket() async {
    final epoch = ++_connectEpoch;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    await _closeSocket();
    if (epoch != _connectEpoch || _manualDisconnect) return;
    _activeUsedProxy = null;

    final uri = buildWebSocketUri(_relayUrl, _roomCode);
    if (uri == null) {
      _setState(WsConnectionState.disconnected);
      return;
    }

    _setState(WsConnectionState.connecting);
    try {
      final ws = await ProxyService.connectWebSocket(
        uri,
        _proxySettings,
        onProxySelected: (p) => _activeUsedProxy = p,
      );
      if (epoch != _connectEpoch || _manualDisconnect) {
        try {
          await ws.close();
        } catch (_) {}
        return;
      }
      _socket = ws;
      _lastRxAt = DateTime.now();

      _reconnectAttempts = 0;
      _setState(WsConnectionState.connected);

      _subscription = ws.listen(
        (raw) {
          if (epoch != _connectEpoch) return;
          _lastRxAt = DateTime.now();
          _handleRawMessage(raw);
        },
        onError: (Object err) {
          if (epoch != _connectEpoch) return;
          _errorController.add('WebSocket error: $err');
          _handleSocketClosed();
        },
        onDone: () {
          if (epoch != _connectEpoch) return;
          final closeCode = ws.closeCode;
          if (closeCode == BbblConstants.roomFullCloseCode) {
            _blockedByRoomFull = true;
            _setState(WsConnectionState.roomFull);
            return;
          }
          _handleSocketClosed();
        },
        cancelOnError: false,
      );

      sendRaw({
        'type': BbblConstants.pktJoin,
        'room_code': _roomCode,
        'user_id': _userId,
        'display_name': _displayName,
        if (_avatarData != null) 'avatar_data': _avatarData,
      });

      _heartbeatTimer = Timer.periodic(BbblConstants.heartbeatInterval, (_) {
        if (epoch != _connectEpoch) return;
        if (DateTime.now().difference(_lastRxAt).inSeconds > 50) {
          _handleSocketClosed();
          return;
        }
        sendRaw({'type': BbblConstants.pktHeartbeat, 'include_peers': true});
      });
    } catch (e) {
      if (epoch != _connectEpoch || _manualDisconnect) return;
      _errorController.add('Connection failed: $e');
      _setState(WsConnectionState.error);
      _scheduleReconnect();
    }
  }

  void _handleSocketClosed() {
    _heartbeatTimer?.cancel();
    if (_manualDisconnect || _blockedByRoomFull) return;
    _setState(WsConnectionState.disconnected);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_manualDisconnect || _blockedByRoomFull || _relayUrl.isEmpty) return;
    _reconnectTimer?.cancel();
    final delaySecs = (2 << _reconnectAttempts).clamp(2, 30);
    _reconnectAttempts = (_reconnectAttempts + 1).clamp(0, 6);
    _reconnectTimer = Timer(Duration(seconds: delaySecs), _openSocket);
  }

  void _handleRawMessage(dynamic raw) {
    if (raw is! String) return;
    Map<String, dynamic> packet;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      packet = decoded;
    } catch (_) {
      return;
    }

    final type = (packet['type'] ?? '').toString();
    if (packet['storage_stats'] is Map<String, dynamic>) {
      _storageStatsController.add(
        StorageStats.fromJson(packet['storage_stats'] as Map<String, dynamic>),
      );
    }

    switch (type) {
      case BbblConstants.srvRoomFull:
        _blockedByRoomFull = true;
        _reconnectTimer?.cancel();
        _heartbeatTimer?.cancel();
        _setState(WsConnectionState.roomFull);
        _roomFullController.add(
          RoomFullEvent(
            roomCode: (packet['room_code'] ?? _roomCode).toString(),
            maxUsers: (packet['max_users'] is num)
                ? (packet['max_users'] as num).toInt()
                : BbblConstants.maxUsersPerRoom,
            message: (packet['message'] ??
                    'This room is full. Each room supports a maximum of 2 people.')
                .toString(),
          ),
        );
        break;

      case BbblConstants.srvHeartbeatAck:
        final hbPeersRaw = (packet['peers'] as List<dynamic>?) ?? const [];
        for (final item in hbPeersRaw) {
          if (item is Map<String, dynamic>) {
            try {
              _presenceController.add(UserPresence.fromJson(item));
            } catch (_) {}
          }
        }
        break;

      case BbblConstants.srvRoomSnapshot:
        final peersRaw = (packet['peers'] as List<dynamic>?) ?? const [];
        final messagesRaw = (packet['messages'] as List<dynamic>?) ?? const [];
        final schedulesRaw = (packet['schedules'] as List<dynamic>?) ?? const [];
        final statsRaw = packet['storage_stats'] as Map<String, dynamic>?;
        final parsedPeers = <UserPresence>[];
        for (final item in peersRaw) {
          if (item is Map<String, dynamic>) {
            try {
              parsedPeers.add(UserPresence.fromJson(item));
            } catch (_) {}
          }
        }
        final parsedMessages = <ChatMessage>[];
        for (final item in messagesRaw) {
          if (item is Map<String, dynamic>) {
            try {
              parsedMessages.add(ChatMessage.fromJson(item));
            } catch (_) {}
          }
        }
        final parsedSchedules = <SyncedSchedule>[];
        for (final item in schedulesRaw) {
          if (item is Map<String, dynamic>) {
            try {
              parsedSchedules.add(SyncedSchedule.fromJson(item));
            } catch (_) {}
          }
        }
        StorageStats parsedStats = StorageStats.empty;
        if (statsRaw != null) {
          try {
            parsedStats = StorageStats.fromJson(statsRaw);
          } catch (_) {}
        }
        _snapshotController.add(
          RoomSnapshotEvent(
            roomCode: (packet['room_code'] ?? _roomCode).toString(),
            peers: parsedPeers,
            messages: parsedMessages,
            schedules: parsedSchedules,
            storageStats: parsedStats,
          ),
        );
        break;

      case BbblConstants.srvMessagesBatch:
        final batchRaw = (packet['messages'] as List<dynamic>?) ?? const [];
        final batch = <ChatMessage>[];
        for (final item in batchRaw) {
          if (item is Map<String, dynamic>) {
            try {
              batch.add(ChatMessage.fromJson(item));
            } catch (_) {}
          }
        }
        if (batch.isNotEmpty) {
          _messagesBatchController.add(batch);
        }
        break;

      case BbblConstants.srvPresenceChanged:
        if (packet['presence'] is Map<String, dynamic>) {
          try {
            _presenceController.add(
              UserPresence.fromJson(packet['presence'] as Map<String, dynamic>),
            );
          } catch (_) {}
        }
        break;

      case BbblConstants.srvMessageReceived:
        if (packet['message'] is Map<String, dynamic>) {
          try {
            _messageController.add(
              ChatMessage.fromJson(packet['message'] as Map<String, dynamic>),
            );
          } catch (_) {}
        }
        break;

      case BbblConstants.srvMessageUpdated:
        if (packet['message'] is Map<String, dynamic>) {
          _messageUpdatedController.add(
            ChatMessage.fromJson(packet['message'] as Map<String, dynamic>),
          );
        }
        break;

      case BbblConstants.srvMessageDeleted:
        final id = (packet['message_id'] ?? '').toString();
        if (id.isNotEmpty) _messageDeletedController.add(id);
        break;

      case BbblConstants.srvMessagesRead:
        final readerId = (packet['reader_id'] ?? '').toString();
        final ids = ((packet['message_ids'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList();
        if (readerId.isNotEmpty && ids.isNotEmpty) {
          _messagesReadController.add((readerId: readerId, ids: ids));
        }
        break;

      case BbblConstants.srvPeerTyping:
        _typingController.add(
          TypingEvent(
            userId: (packet['user_id'] ?? '').toString(),
            displayName: (packet['display_name'] ?? 'Friend').toString(),
            isTyping: packet['is_typing'] == true,
          ),
        );
        break;

      case BbblConstants.srvScheduleUpserted:
        if (packet['schedule'] is Map<String, dynamic>) {
          _scheduleUpsertController.add(
            SyncedSchedule.fromJson(packet['schedule'] as Map<String, dynamic>),
          );
        }
        break;

      case BbblConstants.srvScheduleRemoved:
        final id = (packet['schedule_id'] ?? '').toString();
        if (id.isNotEmpty) _scheduleRemoveController.add(id);
        break;

      case BbblConstants.srvNudgeReceived:
        _nudgeController.add(
          NudgeEvent(
            fromUserId: (packet['from_user_id'] ?? '').toString(),
            fromName: (packet['from_name'] ?? 'Friend').toString(),
            reason: (packet['reason'] ?? 'Hey! Are you around?').toString(),
            timestamp: DateTime.tryParse((packet['timestamp'] ?? '').toString()) ??
                DateTime.now().toUtc(),
          ),
        );
        break;

      case BbblConstants.srvHistoryCleared:
        final statsRaw = packet['storage_stats'] as Map<String, dynamic>?;
        _historyClearedController.add(
          statsRaw != null ? StorageStats.fromJson(statsRaw) : StorageStats.empty,
        );
        break;

      case BbblConstants.srvError:
        _errorController.add((packet['message'] ?? 'Relay error').toString());
        break;

      default:
        break;
    }
  }

  void sendRaw(Map<String, dynamic> payload) {
    final sock = _socket;
    if (sock == null || _state != WsConnectionState.connected) return;
    try {
      sock.add(jsonEncode(payload));
    } catch (_) {}
  }

  void sendMessage({
    String body = '',
    String? imageData,
    String? replyToId,
    String? replyToSender,
    String? replyToBody,
  }) {
    sendRaw({
      'type': BbblConstants.pktSendMessage,
      'body': body,
      if (imageData != null && imageData.isNotEmpty) 'image_data': imageData,
      if (replyToId != null && replyToId.isNotEmpty) 'reply_to_id': replyToId,
      if (replyToSender != null && replyToSender.isNotEmpty) 'reply_to_sender': replyToSender,
      if (replyToBody != null && replyToBody.isNotEmpty) 'reply_to_body': replyToBody,
    });
  }

  void editMessage({required String messageId, required String body}) {
    sendRaw({
      'type': BbblConstants.pktEditMessage,
      'message_id': messageId,
      'body': body,
    });
  }

  void deleteMessage(String messageId) {
    sendRaw({
      'type': BbblConstants.pktDeleteMessage,
      'message_id': messageId,
    });
  }

  void reactMessage({required String messageId, required String emoji}) {
    sendRaw({
      'type': BbblConstants.pktReactMessage,
      'message_id': messageId,
      'emoji': emoji,
    });
  }

  void pinMessage({required String messageId, required bool pinned}) {
    sendRaw({
      'type': BbblConstants.pktPinMessage,
      'message_id': messageId,
      'pinned': pinned,
    });
  }

  void markMessagesRead(List<String> messageIds) {
    if (messageIds.isEmpty) return;
    sendRaw({
      'type': BbblConstants.pktMarkRead,
      'message_ids': messageIds,
    });
  }

  void sendTyping(bool isTyping) {
    sendRaw({
      'type': BbblConstants.pktTyping,
      'is_typing': isTyping,
    });
  }

  void updatePresence({
    required PresenceStatus status,
    required String location,
    required String customNote,
    String? avatarData,
    DateTime? returnAt,
    bool updatedViaVoice = false,
  }) {
    sendRaw({
      'type': BbblConstants.pktUpdatePresence,
      'status': status.wire,
      'location': location,
      'custom_note': customNote,
      'return_at': returnAt?.toUtc().toIso8601String(),
      'updated_via_voice': updatedViaVoice,
      if (avatarData != null) 'avatar_data': avatarData,
    });
  }

  void createSchedule({
    required String title,
    required String note,
    required DateTime scheduledFor,
  }) {
    sendRaw({
      'type': BbblConstants.pktCreateSchedule,
      'title': title,
      'note': note,
      'scheduled_for': scheduledFor.toUtc().toIso8601String(),
    });
  }

  void respondSchedule({
    required String scheduleId,
    required ScheduleStatus status,
    int? snoozeMinutes,
  }) {
    sendRaw({
      'type': BbblConstants.pktRespondSchedule,
      'schedule_id': scheduleId,
      'status': status.wire,
      if (snoozeMinutes != null) 'snooze_minutes': snoozeMinutes,
    });
  }

  void cancelSchedule(String scheduleId) {
    sendRaw({
      'type': BbblConstants.pktCancelSchedule,
      'schedule_id': scheduleId,
    });
  }

  void sendNudge(String reason) {
    sendRaw({
      'type': BbblConstants.pktNudge,
      'reason': reason,
    });
  }

  void requestPeersSync() {
    if (_state != WsConnectionState.connected || _userId.isEmpty) return;
    sendRaw({
      'type': BbblConstants.pktJoin,
      'room_code': _roomCode,
      'user_id': _userId,
      'display_name': _displayName,
      if (_avatarData != null) 'avatar_data': _avatarData,
    });
    sendRaw({'type': BbblConstants.pktHeartbeat, 'include_peers': true});
  }

  void clearRoomHistory() {
    sendRaw({'type': BbblConstants.pktClearHistory});
  }

  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
    await _snapshotController.close();
    await _messagesBatchController.close();
    await _presenceController.close();
    await _messageController.close();
    await _messageUpdatedController.close();
    await _messageDeletedController.close();
    await _messagesReadController.close();
    await _typingController.close();
    await _scheduleUpsertController.close();
    await _scheduleRemoveController.close();
    await _nudgeController.close();
    await _storageStatsController.close();
    await _roomFullController.close();
    await _historyClearedController.close();
    await _errorController.close();
  }
}
