import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'constants/protocol_constants.dart';
import 'utils/formatters.dart';
import 'models/app_settings.dart';
import 'models/chat_message.dart';
import 'models/storage_stats.dart';
import 'models/synced_schedule.dart';
import 'models/user_presence.dart';
import '../services/audio_stt_service.dart';
import '../services/cloudflare_deployer.dart';
import '../services/game_detector_service.dart';
import '../services/notification_service.dart';
import '../services/storage_service.dart';
import '../services/ws_service.dart';

class ToastNotice {
  ToastNotice({
    required this.id,
    required this.title,
    required this.message,
    this.isError = false,
    this.senderName,
    this.senderAvatar,
    this.senderStatus,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now().toUtc();

  final int id;
  final String title;
  final String message;
  final bool isError;
  final String? senderName;
  final String? senderAvatar;
  final PresenceStatus? senderStatus;
  final DateTime timestamp;
}

/// Central ChangeNotifier state coordinator for BBBL.
class AppController extends ChangeNotifier {
  AppController({
    StorageService? storage,
    WsService? ws,
    CloudflareDeployer? deployer,
    GameDetectorService? gameDetector,
    AudioSttService? audioStt,
    NotificationService? notifications,
  })  : _storage = storage ?? StorageService(),
        _ws = ws ?? WsService(),
        _deployer = deployer ?? CloudflareDeployer(),
        _gameDetector = gameDetector ?? GameDetectorService(),
        _audioStt = audioStt ?? AudioSttService(),
        _notifications = notifications ?? NotificationService();

  final StorageService _storage;
  final WsService _ws;
  final CloudflareDeployer _deployer;
  final GameDetectorService _gameDetector;
  final AudioSttService _audioStt;
  final NotificationService _notifications;

  CloudflareDeployer get deployer => _deployer;
  AudioSttService get audioStt => _audioStt;
  GameDetectorService get gameDetector => _gameDetector;

  AppSettings _settings = const AppSettings(
    userId: '',
    displayName: 'Player',
    roomCode: BbblConstants.defaultRoomCode,
    relayUrl: '',
  );
  AppSettings get settings => _settings;

  bool _initialized = false;
  bool get initialized => _initialized;

  WsConnectionState _connectionState = WsConnectionState.disconnected;
  WsConnectionState get connectionState => _connectionState;

  RoomFullEvent? _roomFullEvent;
  RoomFullEvent? get roomFullEvent => _roomFullEvent;

  final List<UserPresence> _peers = <UserPresence>[];
  List<UserPresence> get peers => List.unmodifiable(_peers);

  final List<ChatMessage> _messages = <ChatMessage>[];
  final Set<String> _hiddenMessageIds = <String>{};
  final Set<String> _pendingDeleteIds = <String>{};
  List<ChatMessage> get messages => List.unmodifiable(
        _messages.where((m) => !_hiddenMessageIds.contains(m.id)),
      );

  final List<SyncedSchedule> _schedules = <SyncedSchedule>[];
  List<SyncedSchedule> get schedules => List.unmodifiable(_schedules);

  StorageStats _storageStats = StorageStats.empty;
  StorageStats get storageStats => _storageStats;

  bool _friendIsTyping = false;
  bool get friendIsTyping => _friendIsTyping;
  Timer? _friendTypingResetTimer;

  String? _detectedGame;
  String? get detectedGame => _detectedGame;

  PresenceStatus _preAutoStatus = PresenceStatus.online;
  String _preAutoLocation = 'At Desk';
  String _preAutoNote = '';
  bool _inAutoGame = false;
  bool _inAutoIdle = false;

  ToastNotice? _activeToast;
  ToastNotice? get activeToast => _activeToast;
  Timer? _toastTimer;
  int _toastCounter = 0;
  String? _lastRelayError;
  DateTime? _lastRelayErrorAt;

  final Set<String> _alertedScheduleIds = <String>{};
  Timer? _backgroundTickTimer;
  Timer? _syncWatchdogTimer;
  Timer? _syncWatchdogRetryTimer;
  bool _snapshotReceived = false;
  bool _isWindowVisibleAndFocused = true;
  bool get isWindowActive => _isWindowVisibleAndFocused;

  void setWindowActive(bool active) {
    if (_isWindowVisibleAndFocused == active) return;
    _isWindowVisibleAndFocused = active;
    if (active) {
      _markUnreadFriendMessages();
    }
  }
  final List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];

  UserPresence get selfPresence {
    for (final p in _peers) {
      if (p.userId == _settings.userId) return p;
    }
    return UserPresence(
      userId: _settings.userId,
      displayName: _settings.displayName,
      status: _connectionState == WsConnectionState.connected
          ? PresenceStatus.online
          : PresenceStatus.offline,
      location: 'At Desk',
      customNote: '',
      avatarData: _settings.avatarData,
      lastSeen: DateTime.now().toUtc(),
    );
  }

  UserPresence? get friendPresence {
    for (final p in _peers) {
      if (p.userId != _settings.userId) return p;
    }
    return null;
  }

  int get activeScheduleCount => _schedules.where((s) => s.isActive).length;

  Future<void> initialize() async {
    _settings = await _storage.loadSettings();
    _hiddenMessageIds.addAll(await _storage.loadHiddenMessageIds());
    _pendingDeleteIds.addAll(await _storage.loadPendingDeleteIds());
    await _notifications.initialize();
    await _audioStt.refreshMicrophones();
    await _gameDetector.initialize();

    _bindStreams();

    if (_settings.autoGameDetect) {
      _gameDetector.start();
    }

    _backgroundTickTimer = Timer.periodic(
      BbblConstants.scheduleCheckInterval,
      (_) => _onBackgroundTick(),
    );

    _initialized = true;
    notifyListeners();

    if (_settings.hasRelayUrl) {
      await connectRelay();
    }
  }

  void _bindStreams() {
    _subs.add(_ws.stateStream.listen((state) {
      _connectionState = state;
      if (state == WsConnectionState.connected) {
        _roomFullEvent = null;
        _snapshotReceived = false;
        _schedulePartnerSyncWatchdog();
      } else {
        _cancelPartnerSyncWatchdog();
      }
      notifyListeners();
    }));

    _subs.add(_ws.snapshotStream.listen((snap) {
      _snapshotReceived = true;
      _peers
        ..clear()
        ..addAll(snap.peers);
      if (friendPresence != null) {
        _cancelPartnerSyncWatchdog();
      }
      _messages
        ..clear()
        ..addAll(snap.messages);
      _schedules
        ..clear()
        ..addAll(snap.schedules);
      _storageStats = snap.storageStats;
      if (_pendingDeleteIds.isNotEmpty) {
        final serverIds = snap.messages.map((m) => m.id).toSet();
        final confirmedGone = _pendingDeleteIds.where((id) => !serverIds.contains(id)).toList();
        if (confirmedGone.isNotEmpty) {
          _pendingDeleteIds.removeAll(confirmedGone);
          unawaited(_storage.savePendingDeleteIds(_pendingDeleteIds));
        }
        for (final stillThere in _pendingDeleteIds) {
          if (serverIds.contains(stillThere)) {
            _ws.deleteMessage(stillThere);
          }
        }
      }
      _markUnreadFriendMessages();
      final running = _settings.autoGameDetect ? _gameDetector.scanNow() : null;
      if (running != null) {
        _applyAutoGame(running);
      } else {
        final cur = selfPresence;
        final noteLower = cur.customNote.trim().toLowerCase();
        final isStaleFalseGame = noteLower.contains('last man standing') ||
            (cur.location == 'In Game' && noteLower.startsWith('playing '));
        if (isStaleFalseGame) {
          _inAutoGame = false;
          updatePresence(
            status: cur.status == PresenceStatus.gaming ? PresenceStatus.online : cur.status,
            location: 'At Desk',
            customNote: '',
          );
        }
      }
      notifyListeners();
    }));

    _subs.add(_ws.messagesBatchStream.listen((batch) {
      var changed = false;
      final existingIds = _messages.map((m) => m.id).toSet();
      for (final m in batch) {
        if (_pendingDeleteIds.contains(m.id)) {
          _ws.deleteMessage(m.id);
          continue;
        }
        if (existingIds.add(m.id)) {
          _messages.add(m);
          changed = true;
        }
      }
      if (changed) {
        _messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        _markUnreadFriendMessages();
        notifyListeners();
      }
    }));

    _subs.add(_ws.presenceStream.listen((presence) {
      final idx = _peers.indexWhere((p) => p.userId == presence.userId);
      if (idx >= 0) {
        _peers[idx] = presence;
      } else {
        _peers.add(presence);
      }
      if (presence.userId != _settings.userId) {
        _cancelPartnerSyncWatchdog();
      }
      notifyListeners();
    }));

    _subs.add(_ws.messageStream.listen((msg) {
      if (_messages.any((m) => m.id == msg.id)) return;
      _messages.add(msg);
      if (_messages.length > BbblConstants.maxHistoryMessages) {
        _messages.removeRange(0, _messages.length - BbblConstants.maxHistoryMessages);
      }
      if (msg.senderId != _settings.userId) {
        _ensurePartnerHydrated(
          userId: msg.senderId,
          displayName: msg.senderName,
          lastSeen: msg.timestamp,
        );
        _friendIsTyping = false;
        if (_isWindowVisibleAndFocused) {
          _ws.markMessagesRead([msg.id]);
        }
        final friend = friendPresence;
        final preview = msg.hasAudio
            ? 'Voice message (${msg.audioDurationSeconds}s)'
            : (msg.hasFile
                ? 'Sent a file: ${msg.fileName}'
                : (msg.hasText ? msg.body : 'Sent a photo'));

        if (_settings.notificationsEnabled) {
          showToast(
            title: msg.senderName,
            message: preview,
            senderName: msg.senderName,
            senderAvatar: friend?.avatarData,
            senderStatus: friend?.status ?? PresenceStatus.online,
            timestamp: msg.timestamp,
          );
          _notifications.showSystemToast(
            title: '${msg.senderName} • BBBL',
            body: preview,
            playSound: _settings.soundEffectsEnabled,
            urgent: false,
          );
        } else if (_settings.soundEffectsEnabled) {
          _notifications.playChime(urgent: false);
        }
      }
      notifyListeners();
    }));

    _subs.add(_ws.messageUpdatedStream.listen((updated) {
      final idx = _messages.indexWhere((m) => m.id == updated.id);
      if (idx >= 0) {
        _messages[idx] = updated;
        notifyListeners();
      }
    }));

    _subs.add(_ws.messageDeletedStream.listen((msgId) {
      if (_audioStt.playbackState.playingMessageId == msgId) {
        _audioStt.stopPlayback();
      }
      final before = _messages.length;
      _messages.removeWhere((m) => m.id == msgId);
      if (_pendingDeleteIds.remove(msgId)) {
        unawaited(_storage.savePendingDeleteIds(_pendingDeleteIds));
      }
      if (_messages.length != before) notifyListeners();
    }));

        _subs.add(_ws.messagesReadStream.listen((ev) {
      var changed = false;
      for (var i = 0; i < _messages.length; i++) {
        final m = _messages[i];
        if (ev.ids.contains(m.id) && !m.readBy.contains(ev.readerId)) {
          _messages[i] = m.copyWith(readBy: [...m.readBy, ev.readerId]);
          changed = true;
        }
      }
      if (changed) notifyListeners();
    }));

    _subs.add(_ws.typingStream.listen((ev) {
      if (ev.userId == _settings.userId) return;
      _ensurePartnerHydrated(
        userId: ev.userId,
        displayName: ev.displayName,
      );
      _friendIsTyping = ev.isTyping;
      _friendTypingResetTimer?.cancel();
      if (ev.isTyping) {
        _friendTypingResetTimer = Timer(const Duration(seconds: 5), () {
          _friendIsTyping = false;
          notifyListeners();
        });
      }
      notifyListeners();
    }));

    _subs.add(_ws.scheduleUpsertStream.listen((schedule) {
      final idx = _schedules.indexWhere((s) => s.id == schedule.id);
      if (idx >= 0) {
        _schedules[idx] = schedule;
      } else {
        _schedules.add(schedule);
      }
      _schedules.sort((a, b) => a.scheduledFor.compareTo(b.scheduledFor));
      if (schedule.createdBy != _settings.userId && _settings.notificationsEnabled) {
        final endLabel = BbblFormatters.formatEndsIn(schedule.scheduledFor);
        showToast(
          title: 'Task • ${schedule.title}',
          message: '${schedule.createdByName} added a task ($endLabel)',
          senderName: schedule.createdByName,
          senderAvatar: friendPresence?.avatarData,
        );
        _notifications.showSystemToast(
          title: 'Task • ${schedule.title}',
          body: '${schedule.createdByName} added a task ($endLabel)',
          playSound: _settings.soundEffectsEnabled,
        );
      }
      notifyListeners();
    }));

    _subs.add(_ws.scheduleRemoveStream.listen((id) {
      _schedules.removeWhere((s) => s.id == id);
      _alertedScheduleIds.remove(id);
      notifyListeners();
    }));

    _subs.add(_ws.nudgeStream.listen((nudge) {
      if (nudge.fromUserId != _settings.userId) {
        _ensurePartnerHydrated(
          userId: nudge.fromUserId,
          displayName: nudge.fromName,
          lastSeen: nudge.timestamp,
        );
      }
      final friend = friendPresence;
      showToast(
        title: 'Nudge from ${nudge.fromName}',
        message: nudge.reason,
        senderName: nudge.fromName,
        senderAvatar: friend?.avatarData,
        senderStatus: friend?.status ?? PresenceStatus.online,
        timestamp: nudge.timestamp,
      );
      if (_settings.notificationsEnabled) {
        _notifications.showSystemToast(
          title: 'BBBL Nudge • ${nudge.fromName}',
          body: nudge.reason,
          playSound: _settings.soundEffectsEnabled,
          urgent: true,
        );
      } else if (_settings.soundEffectsEnabled) {
        _notifications.playChime(urgent: true);
      }
    }));

    _subs.add(_ws.storageStatsStream.listen((stats) {
      _storageStats = stats;
      notifyListeners();
    }));

    _subs.add(_ws.roomFullStream.listen((ev) {
      _roomFullEvent = ev;
      _connectionState = WsConnectionState.roomFull;
      showToast(title: 'Room Full (${ev.roomCode})', message: ev.message, isError: true);
      notifyListeners();
    }));

    _subs.add(_ws.historyClearedStream.listen((stats) {
      _audioStt.stopPlayback();
      _messages.clear();
      if (_pendingDeleteIds.isNotEmpty) {
        _pendingDeleteIds.clear();
        unawaited(_storage.savePendingDeleteIds(_pendingDeleteIds));
      }
      _storageStats = stats;
      showToast(title: 'History Cleared', message: 'All room messages have been cleared.');
      notifyListeners();
    }));

    _subs.add(_ws.errorStream.listen((err) {
      final now = DateTime.now();
      final isDuplicate = _lastRelayError == err &&
          _lastRelayErrorAt != null &&
          now.difference(_lastRelayErrorAt!).inSeconds < 30;
      if (isDuplicate) return;
      _lastRelayError = err;
      _lastRelayErrorAt = now;
      showToast(title: 'Relay Notice', message: err, isError: true);
    }));

    _subs.add(_gameDetector.gameChangedStream.listen((gameName) {
      _detectedGame = gameName;
      if (!_settings.autoGameDetect) {
        notifyListeners();
        return;
      }
      if (gameName != null) {
        _applyAutoGame(gameName);
      } else if (_inAutoGame) {
        _inAutoGame = false;
        updatePresence(
          status: _preAutoStatus,
          location: _preAutoLocation,
          customNote: _preAutoNote,
        );
      }
      notifyListeners();
    }));

    _subs.add(_audioStt.healthStream.listen((_) => notifyListeners()));
  }

  void _applyAutoGame(String gameName) {
    if (!_inAutoGame) {
      final cur = selfPresence;
      _preAutoStatus =
          cur.status == PresenceStatus.gaming ? PresenceStatus.online : cur.status;
      _preAutoLocation = cur.location == 'In Game' ? 'At Desk' : cur.location;
      _preAutoNote = cur.customNote;
      _inAutoGame = true;
    }
    updatePresence(
      status: PresenceStatus.gaming,
      location: 'In Game',
      customNote: 'Playing $gameName',
    );
  }

  void _onBackgroundTick() {
    for (final s in _schedules) {
      if (s.isDue && !_alertedScheduleIds.contains(s.id)) {
        _alertedScheduleIds.add(s.id);
        showToast(title: 'Plan Due Now', message: s.title);
        if (_settings.notificationsEnabled) {
          _notifications.showSystemToast(
            title: 'BBBL Reminder • ${s.title}',
            body: s.note.isNotEmpty ? s.note : 'Scheduled time has arrived!',
            playSound: _settings.soundEffectsEnabled,
            urgent: true,
          );
        }
      }
    }

    if (_settings.autoIdleEnabled &&
        _connectionState == WsConnectionState.connected &&
        !_inAutoGame) {
      final idleSecs = _gameDetector.getSystemIdleSeconds();
      final thresholdSecs = _settings.autoIdleMinutes * 60;
      final cur = selfPresence;

      if (idleSecs >= thresholdSecs && !_inAutoIdle && cur.status == PresenceStatus.online) {
        _preAutoStatus = cur.status;
        _preAutoLocation = cur.location;
        _preAutoNote = cur.customNote;
        _inAutoIdle = true;
        updatePresence(
          status: PresenceStatus.idle,
          location: cur.location,
          customNote: cur.customNote,
        );
      } else if (idleSecs < 20 && _inAutoIdle) {
        _inAutoIdle = false;
        updatePresence(
          status: _preAutoStatus,
          location: _preAutoLocation,
          customNote: _preAutoNote,
        );
      }
    }
    notifyListeners();
  }

  void _markUnreadFriendMessages() {
    if (!_isWindowVisibleAndFocused) return;
    final unreadIds = _messages
        .where((m) => m.senderId != _settings.userId && !m.readBy.contains(_settings.userId))
        .map((m) => m.id)
        .toList();
    if (unreadIds.isNotEmpty) {
      _ws.markMessagesRead(unreadIds);
    }
  }

  Future<void> connectRelay() async {
    _roomFullEvent = null;
    if (!_settings.hasRelayUrl) {
      await _ws.disconnect();
      return;
    }
    await _ws.connect(
      relayUrl: _settings.relayUrl,
      roomCode: _settings.roomCode,
      userId: _settings.userId,
      displayName: _settings.displayName,
      avatarData: _settings.avatarData,
      proxySettings: _settings.proxySettings,
    );
  }

  Future<void> updateSettings(AppSettings updated, {bool reconnect = false}) async {
    final prevGameDetect = _settings.autoGameDetect;
    final relayOrRoomChanged = updated.relayUrl.trim() != _settings.relayUrl.trim() ||
        updated.roomCode.trim().toUpperCase() != _settings.roomCode.trim().toUpperCase() ||
        updated.displayName.trim() != _settings.displayName.trim();
    final avatarChanged = updated.avatarData != _settings.avatarData;
    final proxyChanged = updated.proxySettings.toJsonString() != _settings.proxySettings.toJsonString();

    _settings = updated;
    await _storage.saveSettings(updated);

    if (updated.autoGameDetect && !prevGameDetect) {
      _gameDetector.start();
    } else if (!updated.autoGameDetect && prevGameDetect) {
      _gameDetector.stop();
      _inAutoGame = false;
    }

    if (reconnect || relayOrRoomChanged || proxyChanged) {
      await connectRelay();
    } else if (avatarChanged && _connectionState == WsConnectionState.connected) {
      final cur = selfPresence;
      _ws.updatePresence(
        status: cur.status,
        location: cur.location,
        customNote: cur.customNote,
        avatarData: updated.avatarData,
        returnAt: cur.returnAt,
      );
    }

    notifyListeners();
  }

  void sendMessage({String body = '', String? imageData, ChatMessage? replyTo}) {
    if (_connectionState != WsConnectionState.connected) {
      showToast(
        title: 'Not Connected',
        message: 'Connect a Cloudflare Relay in Settings to send messages.',
        isError: true,
      );
      return;
    }
    _ws.sendMessage(
      body: body,
      imageData: imageData,
      replyToId: replyTo?.id,
      replyToSender: replyTo?.senderName,
      replyToBody: replyTo?.previewText,
    );
  }

  void editMessage({required String messageId, required String body}) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return;
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx >= 0) {
      _messages[idx] = _messages[idx].copyWith(
        body: trimmed,
        editedAt: DateTime.now().toUtc(),
      );
      notifyListeners();
    }
    _ws.editMessage(messageId: messageId, body: trimmed);
  }

  /// One-sided delete (حذف یک‌طرفه): hides the message locally for this user only.
  Future<void> deleteMessageForMe(String messageId) async {
    if (_audioStt.playbackState.playingMessageId == messageId) {
      _audioStt.stopPlayback();
    }
    _hiddenMessageIds.add(messageId);
    notifyListeners();
    await _storage.saveHiddenMessageIds(_hiddenMessageIds);
  }

  /// Two-sided delete (حذف دوطرفه): permanently deletes the message for both users.
  /// Also persists the ID locally and queues server retry on reconnect so deleted
  /// voice/text messages never reappear even if the relay reconnects or runs an older worker.
  Future<void> deleteMessage(String messageId) async {
    if (_audioStt.playbackState.playingMessageId == messageId) {
      _audioStt.stopPlayback();
    }
    _messages.removeWhere((m) => m.id == messageId);
    _hiddenMessageIds.add(messageId);
    _pendingDeleteIds.add(messageId);
    notifyListeners();
    if (_connectionState == WsConnectionState.connected) {
      _ws.deleteMessage(messageId);
    }
    await _storage.saveHiddenMessageIds(_hiddenMessageIds);
    await _storage.savePendingDeleteIds(_pendingDeleteIds);
  }

  /// One-sided clear chat: hides all currently loaded messages locally for this user only.
  Future<void> clearChatForMe() async {
    _audioStt.stopPlayback();
    for (final m in _messages) {
      _hiddenMessageIds.add(m.id);
    }
    notifyListeners();
    await _storage.saveHiddenMessageIds(_hiddenMessageIds);
    showToast(title: 'Chat Cleared', message: 'Messages hidden for you only (one-sided).');
  }

  String buildChatExportText() {
    final buf = StringBuffer();
    buf.writeln('BBBL Chat Export — Room ${_settings.roomCode}');
    buf.writeln('Exported: ${DateTime.now().toLocal()}');
    buf.writeln('Messages: ${messages.length}');
    buf.writeln('----------------------------------------');
    for (final m in messages) {
      final ts = m.timestamp.toLocal().toIso8601String().replaceFirst('T', ' ').substring(0, 19);
      final edited = m.isEdited ? ' (edited)' : '';
      final content = m.hasAudio
          ? '[Voice message ${m.audioDurationSeconds}s]'
          : (m.hasImage
              ? (m.hasText ? '[Photo] ${m.body}' : '[Photo]')
              : m.body);
      buf.writeln('[$ts] ${m.senderName}$edited: $content');
    }
    return buf.toString();
  }

  String buildChatExportJson() {
    final data = {
      'app': 'BBBL',
      'room_code': _settings.roomCode,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'messages': messages.map((m) => {
        'id': m.id,
        'sender_id': m.senderId,
        'sender_name': m.senderName,
        'body': m.hasAudio ? '[Voice message ${m.audioDurationSeconds}s]' : m.body,
        'has_photo': m.hasImage,
        'has_voice': m.hasAudio,
        'timestamp': m.timestamp.toUtc().toIso8601String(),
        'edited_at': m.editedAt?.toUtc().toIso8601String(),
        'pinned': m.pinned,
        'reactions': m.reactions,
      }).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  void reactMessage({required String messageId, required String emoji}) {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx >= 0) {
      final cur = _messages[idx];
      final next = <String, List<String>>{};
      cur.reactions.forEach((k, v) => next[k] = List<String>.from(v));
      final list = next.putIfAbsent(emoji, () => <String>[]);
      if (list.contains(_settings.userId)) {
        list.remove(_settings.userId);
        if (list.isEmpty) next.remove(emoji);
      } else {
        list.add(_settings.userId);
      }
      _messages[idx] = cur.copyWith(reactions: next);
      notifyListeners();
    }
    _ws.reactMessage(messageId: messageId, emoji: emoji);
  }

  void pinMessage({required String messageId, required bool pinned}) {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx >= 0) {
      _messages[idx] = _messages[idx].copyWith(pinned: pinned);
      notifyListeners();
    }
    _ws.pinMessage(messageId: messageId, pinned: pinned);
  }

  void sendVoiceMessage({
    required String audioDataUri,
    required int durationSeconds,
    required List<double> waveform,
  }) {
    sendMessage(
      body: ChatMessage.encodeVoiceMeta(durationSeconds, waveform),
      imageData: audioDataUri,
    );
  }

  void sendFileMessage({
    required String fileName,
    required int fileSizeBytes,
    required String mimeType,
    required String fileDataUri,
    ChatMessage? replyTo,
  }) {
    sendMessage(
      body: ChatMessage.encodeFileMeta(
        name: fileName,
        sizeBytes: fileSizeBytes,
        mime: mimeType,
      ),
      imageData: fileDataUri,
      replyTo: replyTo,
    );
  }

  void setTyping(bool isTyping) {
    _ws.sendTyping(isTyping);
  }

  void updatePresence({
    required PresenceStatus status,
    required String location,
    required String customNote,
    DateTime? returnAt,
    bool updatedViaVoice = false,
  }) {
    if (status != PresenceStatus.gaming) _inAutoGame = false;
    if (status != PresenceStatus.idle) _inAutoIdle = false;

    // Optimistically update local self presence immediately (0ms UI & tray feedback)
    final nowUtc = DateTime.now().toUtc();
    final idx = _peers.indexWhere((p) => p.userId == _settings.userId);
    if (idx >= 0) {
      _peers[idx] = _peers[idx].copyWith(
        status: status,
        location: location,
        customNote: customNote,
        avatarData: _settings.avatarData,
        returnAt: returnAt,
        clearReturnAt: returnAt == null,
        lastSeen: nowUtc,
        updatedViaVoice: updatedViaVoice,
      );
    } else if (_settings.userId.isNotEmpty) {
      _peers.add(
        UserPresence(
          userId: _settings.userId,
          displayName: _settings.displayName,
          status: status,
          location: location,
          customNote: customNote,
          avatarData: _settings.avatarData,
          returnAt: returnAt,
          lastSeen: nowUtc,
          updatedViaVoice: updatedViaVoice,
        ),
      );
    }
    notifyListeners();

    _ws.updatePresence(
      status: status,
      location: location,
      customNote: customNote,
      avatarData: _settings.avatarData,
      returnAt: returnAt,
      updatedViaVoice: updatedViaVoice,
    );
  }

  void createSchedule({
    required String title,
    required String note,
    required DateTime scheduledFor,
  }) {
    _ws.createSchedule(title: title, note: note, scheduledFor: scheduledFor);
  }

  void respondSchedule({
    required String scheduleId,
    required ScheduleStatus status,
    int? snoozeMinutes,
  }) {
    _ws.respondSchedule(
      scheduleId: scheduleId,
      status: status,
      snoozeMinutes: snoozeMinutes,
    );
  }

  void cancelSchedule(String scheduleId) {
    final idx = _schedules.indexWhere((s) => s.id == scheduleId);
    if (idx >= 0 && _schedules[idx].createdBy != _settings.userId) {
      showToast(
        title: 'Cannot Delete Task',
        message: 'Only the person who created this task can delete it.',
        isError: true,
      );
      return;
    }
    _ws.cancelSchedule(scheduleId);
  }

  void sendNudge(String reason) {
    if (_connectionState != WsConnectionState.connected) return;
    _ws.sendNudge(reason);
    showToast(
      title: 'Nudge Sent',
      message: reason,
      senderName: friendPresence?.displayName ?? _settings.displayName,
      senderAvatar: friendPresence?.avatarData ?? _settings.avatarData,
    );
  }

  void clearRoomHistory() {
    _audioStt.stopPlayback();
    if (_messages.isNotEmpty) {
      for (final m in _messages) {
        _hiddenMessageIds.add(m.id);
      }
      _messages.clear();
      unawaited(_storage.saveHiddenMessageIds(_hiddenMessageIds));
      notifyListeners();
    }
    if (_connectionState != WsConnectionState.connected) return;
    _ws.clearRoomHistory();
  }

  Future<void> syncGameDatabase() async {
    final ok = await _gameDetector.syncFromRemote();
    notifyListeners();
    showToast(
      title: ok ? 'Game Database Synced' : 'Using Built-in Game List',
      message: '${_gameDetector.loadedGameCount} Windows games loaded (${_gameDetector.databaseSource}).',
    );
  }

  void playTestChime({bool urgent = false}) {
    _notifications.playChime(urgent: urgent);
    showToast(
      title: 'BBBL Notification',
      message: urgent
          ? 'Nudge & reminder chime preview!'
          : 'Smooth Telegram-style notification & chime preview!',
      senderName: _settings.displayName,
      senderAvatar: _settings.avatarData,
      senderStatus: selfPresence.status,
    );
  }

  Future<void> refreshStorageStats() async {
    if (!_settings.hasRelayUrl) return;
    final stats = await _deployer.fetchRoomStats(
      relayUrl: _settings.relayUrl,
      roomCode: _settings.roomCode,
      proxySettings: _settings.proxySettings,
    );
    if (stats != null) {
      _storageStats = stats;
      notifyListeners();
    }
  }

  void dismissRoomFullBanner() {
    _roomFullEvent = null;
    notifyListeners();
  }

  void showToast({
    required String title,
    required String message,
    bool isError = false,
    String? senderName,
    String? senderAvatar,
    PresenceStatus? senderStatus,
    DateTime? timestamp,
  }) {
    _toastTimer?.cancel();
    _toastCounter++;
    _activeToast = ToastNotice(
      id: _toastCounter,
      title: title,
      message: message,
      isError: isError,
      senderName: senderName,
      senderAvatar: senderAvatar,
      senderStatus: senderStatus,
      timestamp: timestamp,
    );
    notifyListeners();
    _toastTimer = Timer(const Duration(milliseconds: 4200), () {
      _activeToast = null;
      notifyListeners();
    });
  }

  void dismissToast() {
    _toastTimer?.cancel();
    _activeToast = null;
    notifyListeners();
  }

  void _cancelPartnerSyncWatchdog() {
    _syncWatchdogTimer?.cancel();
    _syncWatchdogTimer = null;
    _syncWatchdogRetryTimer?.cancel();
    _syncWatchdogRetryTimer = null;
  }

  void _schedulePartnerSyncWatchdog() {
    _cancelPartnerSyncWatchdog();
    _syncWatchdogTimer = Timer(const Duration(milliseconds: 2500), () {
      if (_connectionState == WsConnectionState.connected &&
          (!_snapshotReceived || friendPresence == null)) {
        _ws.requestPeersSync();
      }
    });
    _syncWatchdogRetryTimer = Timer(const Duration(seconds: 6), () {
      if (_connectionState == WsConnectionState.connected &&
          (!_snapshotReceived || friendPresence == null)) {
        _ws.requestPeersSync();
      }
    });
  }

  void _ensurePartnerHydrated({
    required String userId,
    required String displayName,
    DateTime? lastSeen,
  }) {
    if (userId.isEmpty || userId == _settings.userId) return;
    final idx = _peers.indexWhere((p) => p.userId == userId);
    if (idx < 0) {
      _peers.add(
        UserPresence(
          userId: userId,
          displayName: displayName.trim().isNotEmpty ? displayName.trim() : 'Partner',
          status: PresenceStatus.online,
          location: 'At Desk',
          customNote: '',
          lastSeen: lastSeen ?? DateTime.now().toUtc(),
        ),
      );
      _ws.requestPeersSync();
    }
  }

  @override
  void dispose() {
    _backgroundTickTimer?.cancel();
    _cancelPartnerSyncWatchdog();
    _friendTypingResetTimer?.cancel();
    _toastTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _ws.dispose();
    _gameDetector.dispose();
    _audioStt.dispose();
    _notifications.dispose();
    super.dispose();
  }
}
