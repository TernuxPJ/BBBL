import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'constants/protocol_constants.dart';
import 'utils/formatters.dart';
import 'utils/image_compressor.dart';
import 'models/app_settings.dart';
import 'models/chat_message.dart';
import 'models/storage_stats.dart';
import 'models/synced_schedule.dart';
import 'models/user_presence.dart';
import '../services/audio_stt_service.dart';
import '../services/cloudflare_deployer.dart';
import '../services/game_detector_service.dart';
import '../services/notification_service.dart';
import '../services/proxy_service.dart';
import '../services/storage_service.dart';
import '../services/win32_desktop_helper.dart';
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

  static const _uuid = Uuid();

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

  // Strict 4-condition read-receipt gating state (Phase 4)
  bool _isWindowVisible = true;
  bool _isWindowFocused = true;
  bool _isInTray = false;
  bool _isChatAtBottom = true;

  bool get isWindowVisible => _isWindowVisible;
  bool get isWindowFocused => _isWindowFocused;
  bool get isInTray => _isInTray;
  bool get isChatAtBottom => _isChatAtBottom;
  bool get isWindowActive =>
      _isWindowVisible && _isWindowFocused && !_isInTray;

  /// Read receipts are ONLY allowed when the window is visible (not in tray / not minimized),
  /// actively focused at the OS level, and the chat view is scrolled to the bottom.
  bool get canMarkMessagesRead =>
      _isWindowVisible &&
      _isWindowFocused &&
      !_isInTray &&
      _isChatAtBottom &&
      Win32DesktopHelper.isAppWindowForegroundAndVisible();

  /// Dedicated ValueNotifiers for zero-jank UI updates (Phase 5 & Phase 6)
  final ValueNotifier<int> unreadCountNotifier = ValueNotifier<int>(0);
  final ValueNotifier<List<PendingMediaUpload>> pendingUploadsNotifier =
      ValueNotifier<List<PendingMediaUpload>>(const <PendingMediaUpload>[]);
  final ValueNotifier<Map<String, MediaDownloadState>> downloadsNotifier =
      ValueNotifier<Map<String, MediaDownloadState>>(
    const <String, MediaDownloadState>{},
  );

  // Active upload cancellation flags & in-flight download dedup
  final Set<String> _cancelledUploadIds = <String>{};
  final Set<String> _inFlightDownloads = <String>{};
  final Map<String, Uint8List> _sentLocalBytesByClientId = <String, Uint8List>{};

  int get unreadCount => unreadCountNotifier.value;

  void setWindowState({
    bool? visible,
    bool? focused,
    bool? inTray,
  }) {
    final nextVisible = visible ?? _isWindowVisible;
    final nextFocused = focused ?? _isWindowFocused;
    final nextInTray = inTray ?? _isInTray;

    final trayChanged = nextInTray != _isInTray;
    final changed = nextVisible != _isWindowVisible ||
        nextFocused != _isWindowFocused ||
        trayChanged;

    _isWindowVisible = nextVisible;
    _isWindowFocused = nextFocused;
    _isInTray = nextInTray;

    if (trayChanged) {
      _gameDetector.setBackgroundMode(_isInTray);
    }

    if (changed && canMarkMessagesRead) {
      _markUnreadFriendMessages();
    }
  }

  void setWindowActive(bool active) {
    setWindowState(
      visible: active ? true : _isWindowVisible,
      focused: active,
      inTray: active ? false : _isInTray,
    );
  }

  void setChatAtBottom(bool atBottom) {
    if (_isChatAtBottom == atBottom) return;
    _isChatAtBottom = atBottom;
    if (canMarkMessagesRead) {
      _markUnreadFriendMessages();
    }
  }

  final List<StreamSubscription<dynamic>> _subs =
      <StreamSubscription<dynamic>>[];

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

  void _recomputeUnreadCount() {
    final count = _messages
        .where(
          (m) =>
              !_hiddenMessageIds.contains(m.id) &&
              m.senderId != _settings.userId &&
              !m.readBy.contains(_settings.userId),
        )
        .length;
    if (unreadCountNotifier.value != count) {
      unreadCountNotifier.value = count;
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
        final confirmedGone =
            _pendingDeleteIds.where((id) => !serverIds.contains(id)).toList();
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
      _recomputeUnreadCount();
      _markUnreadFriendMessages();

      if (_settings.autoGameDetect) {
        unawaited(_gameDetector.scanNowAsync().then((running) {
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
                status: cur.status == PresenceStatus.gaming
                    ? PresenceStatus.online
                    : cur.status,
                location: 'At Desk',
                customNote: '',
              );
            }
          }
        }));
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
        _recomputeUnreadCount();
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

    _subs.add(_ws.messageStream.listen((incoming) {
      final msg = incoming.message;
      final clientId = incoming.clientId;

      // Reconcile optimistic upload bubble if this message came from our upload
      if (clientId != null && clientId.isNotEmpty) {
        _removePendingUpload(clientId);
        final localBytes = _sentLocalBytesByClientId.remove(clientId);
        if (localBytes != null && msg.isMediaRef) {
          unawaited(_cacheBytesForMessage(msg, localBytes));
        }
      }

      if (_messages.any((m) => m.id == msg.id)) return;
      _messages.add(msg);
      if (_messages.length > BbblConstants.maxHistoryMessages) {
        _messages.removeRange(
          0,
          _messages.length - BbblConstants.maxHistoryMessages,
        );
      }

      if (msg.senderId != _settings.userId) {
        _ensurePartnerHydrated(
          userId: msg.senderId,
          displayName: msg.senderName,
          lastSeen: msg.timestamp,
        );
        _friendIsTyping = false;

        // STRICT READ-RECEIPT GATE (Phase 4):
        // Never mark seen while minimized to tray, unfocused, or scrolled away.
        if (canMarkMessagesRead) {
          _ws.markMessagesRead([msg.id]);
        }
        _recomputeUnreadCount();

        final friend = friendPresence;
        final preview = msg.previewText;

        if (_settings.notificationsEnabled) {
          // Only show in-app toast if window is visible, and always show system toast when unfocused/in tray
          showToast(
            title: msg.senderName,
            message: preview,
            senderName: msg.senderName,
            senderAvatar: friend?.avatarData,
            senderStatus: friend?.status ?? PresenceStatus.online,
            timestamp: msg.timestamp,
          );
          _notifications.showSystemToast(
            title: msg.senderName,
            body: preview,
            playSound: _settings.soundEffectsEnabled,
            urgent: false,
          );
        } else if (_settings.soundEffectsEnabled) {
          _notifications.playChime(urgent: false);
        }

        // Auto-prefetch small incoming image or voice note refs so playback/thumbnails feel instant
        if (msg.isMediaRef && (msg.hasImage || msg.hasAudio)) {
          unawaited(downloadMediaForMessage(msg));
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
      _recomputeUnreadCount();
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
      if (changed) {
        _recomputeUnreadCount();
        notifyListeners();
      }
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
      if (schedule.createdBy != _settings.userId &&
          _settings.notificationsEnabled) {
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
      showToast(
        title: 'Room Full (${ev.roomCode})',
        message: ev.message,
        isError: true,
      );
      notifyListeners();
    }));

    _subs.add(_ws.historyClearedStream.listen((stats) {
      _audioStt.stopPlayback();
      _messages.clear();
      if (_pendingDeleteIds.isNotEmpty) {
        _pendingDeleteIds.clear();
        unawaited(_storage.savePendingDeleteIds(_pendingDeleteIds));
      }
      _recomputeUnreadCount();
      _storageStats = stats;
      showToast(
        title: 'History Cleared',
        message: 'All room messages have been cleared.',
      );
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
      _preAutoStatus = cur.status == PresenceStatus.gaming
          ? PresenceStatus.online
          : cur.status;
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
    var shouldNotify = false;
    for (final s in _schedules) {
      if (s.isDue && !_alertedScheduleIds.contains(s.id)) {
        _alertedScheduleIds.add(s.id);
        shouldNotify = true;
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

      if (idleSecs >= thresholdSecs &&
          !_inAutoIdle &&
          cur.status == PresenceStatus.online) {
        _preAutoStatus = cur.status;
        _preAutoLocation = cur.location;
        _preAutoNote = cur.customNote;
        _inAutoIdle = true;
        updatePresence(
          status: PresenceStatus.idle,
          location: cur.location,
          customNote: cur.customNote,
        );
        return;
      } else if (idleSecs < 20 && _inAutoIdle) {
        _inAutoIdle = false;
        updatePresence(
          status: _preAutoStatus,
          location: _preAutoLocation,
          customNote: _preAutoNote,
        );
        return;
      }
    }

    // Only notify UI if visible or something actually changed (saves idle CPU when in tray)
    if (shouldNotify || (!_isInTray && _schedules.isNotEmpty)) {
      notifyListeners();
    }
  }

  void _markUnreadFriendMessages() {
    if (!canMarkMessagesRead) return;
    final unreadIds = _messages
        .where(
          (m) =>
              !_hiddenMessageIds.contains(m.id) &&
              m.senderId != _settings.userId &&
              !m.readBy.contains(_settings.userId),
        )
        .map((m) => m.id)
        .toList();
    if (unreadIds.isNotEmpty) {
      _ws.markMessagesRead(unreadIds);
      // Optimistically mark locally so unread badge clears immediately on restore
      for (var i = 0; i < _messages.length; i++) {
        final m = _messages[i];
        if (unreadIds.contains(m.id) && !m.readBy.contains(_settings.userId)) {
          _messages[i] = m.copyWith(readBy: [...m.readBy, _settings.userId]);
        }
      }
      _recomputeUnreadCount();
      notifyListeners();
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

  Future<void> updateSettings(
    AppSettings updated, {
    bool reconnect = false,
  }) async {
    final prevGameDetect = _settings.autoGameDetect;
    final relayOrRoomChanged =
        updated.relayUrl.trim() != _settings.relayUrl.trim() ||
            updated.roomCode.trim().toUpperCase() !=
                _settings.roomCode.trim().toUpperCase() ||
            updated.displayName.trim() != _settings.displayName.trim();
    final avatarChanged = updated.avatarData != _settings.avatarData;
    final proxyChanged = updated.proxySettings.toJsonString() !=
        _settings.proxySettings.toJsonString();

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
    } else if (avatarChanged &&
        _connectionState == WsConnectionState.connected) {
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

  void sendMessage({
    String body = '',
    String? imageData,
    ChatMessage? replyTo,
  }) {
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

  // ===========================================================================
  // Phase 6: Unified Voice, Image & File Sending with Live Upload Progress
  // ===========================================================================

  Future<void> sendVoiceMessageWithProgress({
    required Uint8List wavBytes,
    required int durationSeconds,
    required List<double> waveform,
    ChatMessage? replyTo,
  }) async {
    if (_connectionState != WsConnectionState.connected) {
      showToast(
        title: 'Not Connected',
        message: 'Connect a Cloudflare Relay in Settings to send voice notes.',
        isError: true,
      );
      return;
    }
    if (wavBytes.length > BbblConstants.maxMediaUploadBytes) {
      showToast(
        title: 'Voice Note Too Large',
        message: 'Maximum voice message size is 10 MB.',
        isError: true,
      );
      return;
    }

    final clientId = 'up_${_uuid.v4()}';
    final item = PendingMediaUpload(
      clientId: clientId,
      kind: MediaTransferKind.voice,
      senderId: _settings.userId,
      senderName: _settings.displayName,
      timestamp: DateTime.now().toUtc(),
      fileName: 'voice_${DateTime.now().millisecondsSinceEpoch}.wav',
      mimeType: 'audio/wav',
      totalBytes: wavBytes.length,
      transferredBytes: 0,
      status: MediaTransferStatus.uploading,
      body: ChatMessage.encodeVoiceMeta(durationSeconds, waveform),
      rawBytes: wavBytes,
      durationSeconds: durationSeconds,
      waveform: waveform,
      replyToId: replyTo?.id,
      replyToSender: replyTo?.senderName,
      replyToBody: replyTo?.previewText,
    );
    await _runMediaUpload(item);
  }

  Future<void> sendImageWithProgress({
    required Uint8List rawBytes,
    String fileName = 'photo.jpg',
    String caption = '',
    ChatMessage? replyTo,
  }) async {
    if (_connectionState != WsConnectionState.connected) {
      showToast(
        title: 'Not Connected',
        message: 'Connect a Cloudflare Relay in Settings to send photos.',
        isError: true,
      );
      return;
    }

    // Compress off the UI thread so chat stays at full FPS
    final compressed = await ImageCompressor.compressChatPhotoBytesAsync(rawBytes);
    final payloadBytes = compressed ?? rawBytes;
    if (payloadBytes.length > BbblConstants.maxMediaUploadBytes) {
      showToast(
        title: 'Image Too Large',
        message: 'Maximum image size is 10 MB.',
        isError: true,
      );
      return;
    }

    final clientId = 'up_${_uuid.v4()}';
    final item = PendingMediaUpload(
      clientId: clientId,
      kind: MediaTransferKind.image,
      senderId: _settings.userId,
      senderName: _settings.displayName,
      timestamp: DateTime.now().toUtc(),
      fileName: fileName.trim().isNotEmpty ? fileName.trim() : 'photo.jpg',
      mimeType: compressed != null ? 'image/jpeg' : 'image/png',
      totalBytes: payloadBytes.length,
      transferredBytes: 0,
      status: MediaTransferStatus.uploading,
      body: caption.trim(),
      rawBytes: payloadBytes,
      previewBytes: payloadBytes,
      caption: caption.trim(),
      replyToId: replyTo?.id,
      replyToSender: replyTo?.senderName,
      replyToBody: replyTo?.previewText,
    );
    await _runMediaUpload(item);
  }

  Future<void> sendFileWithProgress({
    required Uint8List rawBytes,
    required String fileName,
    required String mimeType,
    String caption = '',
    ChatMessage? replyTo,
  }) async {
    if (_connectionState != WsConnectionState.connected) {
      showToast(
        title: 'Not Connected',
        message: 'Connect a Cloudflare Relay in Settings to send files.',
        isError: true,
      );
      return;
    }
    if (rawBytes.length > BbblConstants.maxMediaUploadBytes) {
      showToast(
        title: 'File Too Large',
        message: 'Maximum file size is 10 MB per attachment.',
        isError: true,
      );
      return;
    }

    final safeName = fileName.trim().isNotEmpty ? fileName.trim() : 'file.bin';
    final clientId = 'up_${_uuid.v4()}';
    final item = PendingMediaUpload(
      clientId: clientId,
      kind: MediaTransferKind.file,
      senderId: _settings.userId,
      senderName: _settings.displayName,
      timestamp: DateTime.now().toUtc(),
      fileName: safeName,
      mimeType: mimeType.trim().isNotEmpty
          ? mimeType.trim()
          : 'application/octet-stream',
      totalBytes: rawBytes.length,
      transferredBytes: 0,
      status: MediaTransferStatus.uploading,
      body: ChatMessage.encodeFileMeta(
        name: safeName,
        sizeBytes: rawBytes.length,
        mime: mimeType,
        caption: caption.trim(),
      ),
      rawBytes: rawBytes,
      caption: caption.trim(),
      replyToId: replyTo?.id,
      replyToSender: replyTo?.senderName,
      replyToBody: replyTo?.previewText,
    );
    await _runMediaUpload(item);
  }

  void cancelMediaUpload(String clientId) {
    _cancelledUploadIds.add(clientId);
    _ws.sendMediaUploadCancel(clientId);
    _sentLocalBytesByClientId.remove(clientId);
    _removePendingUpload(clientId);
  }

  Future<void> retryMediaUpload(String clientId) async {
    final existing = pendingUploadsNotifier.value
        .where((u) => u.clientId == clientId)
        .firstOrNull;
    if (existing == null) return;
    _cancelledUploadIds.remove(clientId);
    await _runMediaUpload(
      existing.copyWith(
        transferredBytes: 0,
        status: MediaTransferStatus.uploading,
        clearError: true,
      ),
    );
  }

  void _upsertPendingUpload(PendingMediaUpload item) {
    final list = List<PendingMediaUpload>.from(pendingUploadsNotifier.value);
    final idx = list.indexWhere((u) => u.clientId == item.clientId);
    if (idx >= 0) {
      list[idx] = item;
    } else {
      list.add(item);
    }
    pendingUploadsNotifier.value = List.unmodifiable(list);
  }

  void _removePendingUpload(String clientId) {
    final list = List<PendingMediaUpload>.from(pendingUploadsNotifier.value);
    final before = list.length;
    list.removeWhere((u) => u.clientId == clientId);
    if (list.length != before) {
      pendingUploadsNotifier.value = List.unmodifiable(list);
    }
  }

  Future<void> _runMediaUpload(PendingMediaUpload item) async {
    _cancelledUploadIds.remove(item.clientId);
    _upsertPendingUpload(item);
    _sentLocalBytesByClientId[item.clientId] = item.rawBytes;

    try {
      if (_ws.supportsChunkedMedia) {
        await _uploadViaChunkedWs(item);
      } else {
        await _uploadViaLegacyInlineWs(item);
      }
    } catch (e) {
      if (_cancelledUploadIds.contains(item.clientId)) return;
      _upsertPendingUpload(
        item.copyWith(
          status: MediaTransferStatus.failed,
          errorMessage: e.toString().replaceFirst('Exception: ', ''),
        ),
      );
    }
  }

  Future<void> _uploadViaChunkedWs(PendingMediaUpload item) async {
    final bytes = item.rawBytes;
    const chunkSize = BbblConstants.mediaChunkRawBytes;
    final totalChunks = max(1, (bytes.length / chunkSize).ceil());

    final relayErrorCompleter = Completer<Object?>();
    unawaited(relayErrorCompleter.future.catchError((Object _) => null));
    final readyFuture = _ws.mediaUploadReadyStream
        .firstWhere((id) => id == item.clientId)
        .timeout(const Duration(seconds: 20));

    final errSub = _ws.mediaUploadErrorStream.listen((err) {
      if (err.uploadId == item.clientId && !relayErrorCompleter.isCompleted) {
        relayErrorCompleter.completeError(Exception(err.message));
      }
    });

    try {
      final started = _ws.sendMediaUploadStart(
        uploadId: item.clientId,
        fileName: item.fileName,
        mimeType: item.mimeType,
        totalBytes: bytes.length,
        totalChunks: totalChunks,
      );
      if (!started) {
        throw Exception('Disconnected from relay.');
      }

      await Future.any<Object?>(<Future<Object?>>[
        readyFuture,
        relayErrorCompleter.future,
      ]);

      int sentBytes = 0;
      for (int seq = 0; seq < totalChunks; seq++) {
        if (_cancelledUploadIds.contains(item.clientId)) {
          _ws.sendMediaUploadCancel(item.clientId);
          return;
        }
        final start = seq * chunkSize;
        final end = min(bytes.length, start + chunkSize);
        final slice = Uint8List.sublistView(bytes, start, end);
        final b64 = base64Encode(slice);

        final ackFuture = _ws.mediaChunkAckStream
            .firstWhere((ev) => ev.uploadId == item.clientId && ev.seq == seq)
            .timeout(const Duration(seconds: 30));

        final ok = _ws.sendMediaUploadChunk(
          uploadId: item.clientId,
          seq: seq,
          dataB64: b64,
        );
        if (!ok) {
          throw Exception('Connection lost during upload.');
        }

        await Future.any<Object?>(<Future<Object?>>[
          ackFuture,
          relayErrorCompleter.future,
        ]);
        sentBytes = end;
        _upsertPendingUpload(
          item.copyWith(
            transferredBytes: sentBytes,
            status: MediaTransferStatus.uploading,
          ),
        );
      }

      if (_cancelledUploadIds.contains(item.clientId)) {
        _ws.sendMediaUploadCancel(item.clientId);
        return;
      }

      final finished = _ws.sendMediaUploadFinish(
        uploadId: item.clientId,
        body: item.body,
        replyToId: item.replyToId,
        replyToSender: item.replyToSender,
        replyToBody: item.replyToBody,
        clientId: item.clientId,
      );
      if (!finished) {
        throw Exception('Connection lost finalizing upload.');
      }

      // Safety timeout in case server message echo is delayed
      unawaited(Future<void>.delayed(const Duration(seconds: 12), () {
        if (pendingUploadsNotifier.value
            .any((u) => u.clientId == item.clientId)) {
          _removePendingUpload(item.clientId);
        }
      }));
    } finally {
      await errSub.cancel();
    }
  }

  Future<void> _uploadViaLegacyInlineWs(PendingMediaUpload item) async {
    if (item.rawBytes.length > BbblConstants.maxInlineLegacyBytes) {
      throw Exception(
        'Relay needs update for files > 650 KB. Redeploy relay in Settings.',
      );
    }

    // Encode and report smooth progress
    _upsertPendingUpload(
      item.copyWith(transferredBytes: (item.totalBytes * 0.35).round()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    if (_cancelledUploadIds.contains(item.clientId)) return;

    final dataUri = 'data:${item.mimeType};base64,${base64Encode(item.rawBytes)}';
    _upsertPendingUpload(
      item.copyWith(transferredBytes: (item.totalBytes * 0.85).round()),
    );

    _ws.sendMessage(
      body: item.body,
      imageData: dataUri,
      replyToId: item.replyToId,
      replyToSender: item.replyToSender,
      replyToBody: item.replyToBody,
      clientId: item.clientId,
    );

    // Older relays do not echo client_id, so clear optimistic bubble shortly after send
    unawaited(Future<void>.delayed(const Duration(milliseconds: 900), () {
      _removePendingUpload(item.clientId);
    }));
  }

  // ===========================================================================
  // Phase 6: Incoming Media Download, Local Disk Cache, Open / Save As / Folder
  // ===========================================================================

  Future<Directory> _getMediaCacheDir() async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}${Platform.pathSeparator}BBBL${Platform.pathSeparator}media_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String _safeDiskFileName(ChatMessage msg) {
    String raw;
    if (msg.hasFile) {
      raw = msg.fileName;
    } else if (msg.hasAudio) {
      raw = 'voice_${msg.id}.wav';
    } else {
      raw = 'photo_${msg.id}.jpg';
    }
    final sanitized = raw.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
    return sanitized.isEmpty ? 'bbbl_${msg.id}.bin' : sanitized;
  }

  void _setDownloadState(String messageId, MediaDownloadState state) {
    final next = Map<String, MediaDownloadState>.from(downloadsNotifier.value);
    next[messageId] = state;
    downloadsNotifier.value = Map.unmodifiable(next);
  }

  Future<void> _cacheBytesForMessage(ChatMessage msg, Uint8List bytes) async {
    try {
      final dir = await _getMediaCacheDir();
      final shortId = msg.id.length > 8 ? msg.id.substring(0, 8) : msg.id;
      final filePath =
          '${dir.path}${Platform.pathSeparator}${shortId}_${_safeDiskFileName(msg)}';
      final file = File(filePath);
      await file.writeAsBytes(bytes, flush: true);
      _setDownloadState(
        msg.id,
        MediaDownloadState(
          messageId: msg.id,
          status: MediaTransferStatus.completed,
          transferredBytes: bytes.length,
          totalBytes: bytes.length,
          localPath: filePath,
          bytes: bytes,
        ),
      );
    } catch (_) {}
  }

  /// Downloads (or loads from local cache / inline data URI) a message's media with live progress.
  Future<MediaDownloadState?> downloadMediaForMessage(ChatMessage msg) async {
    final existing = downloadsNotifier.value[msg.id];
    if (existing != null &&
        existing.status == MediaTransferStatus.completed &&
        existing.bytes != null) {
      return existing;
    }
    if (_inFlightDownloads.contains(msg.id)) return existing;
    _inFlightDownloads.add(msg.id);

    try {
      final dir = await _getMediaCacheDir();
      final shortId = msg.id.length > 8 ? msg.id.substring(0, 8) : msg.id;
      final filePath =
          '${dir.path}${Platform.pathSeparator}${shortId}_${_safeDiskFileName(msg)}';
      final cachedFile = File(filePath);

      if (await cachedFile.exists()) {
        final bytes = await cachedFile.readAsBytes();
        if (bytes.isNotEmpty) {
          final done = MediaDownloadState(
            messageId: msg.id,
            status: MediaTransferStatus.completed,
            transferredBytes: bytes.length,
            totalBytes: bytes.length,
            localPath: filePath,
            bytes: bytes,
          );
          _setDownloadState(msg.id, done);
          return done;
        }
      }

      // Case A: Inline data URI
      if (!msg.isMediaRef && msg.imageData != null && msg.imageData!.isNotEmpty) {
        final decoded = ImageCompressor.decodeDataUri(msg.imageData);
        if (decoded == null || decoded.isEmpty) {
          final err = MediaDownloadState(
            messageId: msg.id,
            status: MediaTransferStatus.failed,
            transferredBytes: 0,
            totalBytes: msg.fileSizeBytes,
            errorMessage: 'Failed to decode attachment.',
          );
          _setDownloadState(msg.id, err);
          return err;
        }
        await cachedFile.writeAsBytes(decoded, flush: true);
        final done = MediaDownloadState(
          messageId: msg.id,
          status: MediaTransferStatus.completed,
          transferredBytes: decoded.length,
          totalBytes: decoded.length,
          localPath: filePath,
          bytes: decoded,
        );
        _setDownloadState(msg.id, done);
        return done;
      }

      // Case B: Chunked media ref served from relay HTTP /media
      final mediaId = msg.mediaId;
      if (mediaId == null || mediaId.isEmpty) return null;
      final uri = WsService.buildMediaHttpUri(
        _settings.relayUrl,
        _settings.roomCode,
        mediaId,
      );
      if (uri == null) return null;

      _setDownloadState(
        msg.id,
        MediaDownloadState(
          messageId: msg.id,
          status: MediaTransferStatus.downloading,
          transferredBytes: 0,
          totalBytes: msg.fileSizeBytes,
        ),
      );

      final bytes = await ProxyService.downloadBytesWithProgress(
        uri,
        _settings.proxySettings,
        onProgress: (received, total) {
          _setDownloadState(
            msg.id,
            MediaDownloadState(
              messageId: msg.id,
              status: MediaTransferStatus.downloading,
              transferredBytes: received,
              totalBytes: total > 0 ? total : msg.fileSizeBytes,
            ),
          );
        },
      );

      await cachedFile.writeAsBytes(bytes, flush: true);
      final done = MediaDownloadState(
        messageId: msg.id,
        status: MediaTransferStatus.completed,
        transferredBytes: bytes.length,
        totalBytes: bytes.length,
        localPath: filePath,
        bytes: bytes,
      );
      _setDownloadState(msg.id, done);
      return done;
    } catch (e) {
      final err = MediaDownloadState(
        messageId: msg.id,
        status: MediaTransferStatus.failed,
        transferredBytes: 0,
        totalBytes: msg.fileSizeBytes,
        errorMessage: e.toString().replaceFirst('Exception: ', ''),
      );
      _setDownloadState(msg.id, err);
      return err;
    } finally {
      _inFlightDownloads.remove(msg.id);
    }
  }

  /// Opens a downloaded (or newly downloaded) attachment with the OS default app.
  Future<void> openDownloadedMedia(ChatMessage msg) async {
    final state = await downloadMediaForMessage(msg);
    final path = state?.localPath;
    if (path == null || path.isEmpty) {
      showToast(
        title: 'Open Failed',
        message: 'Could not download this file.',
        isError: true,
      );
      return;
    }
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', path], runInShell: false);
      }
    } catch (e) {
      showToast(title: 'Open Failed', message: '$e', isError: true);
    }
  }

  /// Opens Windows Explorer with the cached attachment highlighted.
  Future<void> showMediaInFolder(ChatMessage msg) async {
    final state = await downloadMediaForMessage(msg);
    final path = state?.localPath;
    if (path == null || path.isEmpty) return;
    try {
      if (Platform.isWindows) {
        await Process.start('explorer', ['/select,$path'], runInShell: false);
      }
    } catch (_) {}
  }

  /// Saves a message's media bytes to a user-chosen destination path.
  Future<bool> saveMediaToPath(ChatMessage msg, String destinationPath) async {
    final state = await downloadMediaForMessage(msg);
    final bytes = state?.bytes;
    if (bytes == null || bytes.isEmpty) return false;
    try {
      await File(destinationPath).writeAsBytes(bytes, flush: true);
      showToast(
        title: 'File Saved',
        message: 'Saved ${_safeDiskFileName(msg)}',
      );
      return true;
    } catch (e) {
      showToast(title: 'Save Failed', message: '$e', isError: true);
      return false;
    }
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

  Future<void> deleteMessageForMe(String messageId) async {
    if (_audioStt.playbackState.playingMessageId == messageId) {
      _audioStt.stopPlayback();
    }
    _hiddenMessageIds.add(messageId);
    _recomputeUnreadCount();
    notifyListeners();
    await _storage.saveHiddenMessageIds(_hiddenMessageIds);
  }

  Future<void> deleteMessage(String messageId) async {
    if (_audioStt.playbackState.playingMessageId == messageId) {
      _audioStt.stopPlayback();
    }
    _messages.removeWhere((m) => m.id == messageId);
    _hiddenMessageIds.add(messageId);
    _pendingDeleteIds.add(messageId);
    _recomputeUnreadCount();
    notifyListeners();
    if (_connectionState == WsConnectionState.connected) {
      _ws.deleteMessage(messageId);
    }
    await _storage.saveHiddenMessageIds(_hiddenMessageIds);
    await _storage.savePendingDeleteIds(_pendingDeleteIds);
  }

  Future<void> clearChatForMe() async {
    _audioStt.stopPlayback();
    for (final m in _messages) {
      _hiddenMessageIds.add(m.id);
    }
    _recomputeUnreadCount();
    notifyListeners();
    await _storage.saveHiddenMessageIds(_hiddenMessageIds);
    showToast(
      title: 'Chat Cleared',
      message: 'Messages hidden for you only (one-sided).',
    );
  }

  String buildChatExportText() {
    final buf = StringBuffer();
    buf.writeln('BBBL Chat Export — Room ${_settings.roomCode}');
    buf.writeln('Exported: ${DateTime.now().toLocal()}');
    buf.writeln('Messages: ${messages.length}');
    buf.writeln('----------------------------------------');
    for (final m in messages) {
      final ts = m.timestamp
          .toLocal()
          .toIso8601String()
          .replaceFirst('T', ' ')
          .substring(0, 19);
      final edited = m.isEdited ? ' (edited)' : '';
      final content = m.hasAudio
          ? '[Voice message ${ChatMessage.formatDurationClock(m.audioDurationSeconds)}]'
          : (m.hasFile
              ? '[File: ${m.fileName}]'
              : (m.hasImage
                  ? (m.hasText ? '[Photo] ${m.body}' : '[Photo]')
                  : m.body));
      buf.writeln('[$ts] ${m.senderName}$edited: $content');
    }
    return buf.toString();
  }

  String buildChatExportJson() {
    final data = {
      'app': 'BBBL',
      'room_code': _settings.roomCode,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'messages': messages
          .map(
            (m) => {
              'id': m.id,
              'sender_id': m.senderId,
              'sender_name': m.senderName,
              'body': m.hasAudio
                  ? '[Voice message ${ChatMessage.formatDurationClock(m.audioDurationSeconds)}]'
                  : (m.hasFile ? '[File: ${m.fileName}]' : m.body),
              'has_photo': m.hasImage,
              'has_voice': m.hasAudio,
              'has_file': m.hasFile,
              'timestamp': m.timestamp.toUtc().toIso8601String(),
              'edited_at': m.editedAt?.toUtc().toIso8601String(),
              'pinned': m.pinned,
              'reactions': m.reactions,
            },
          )
          .toList(),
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
    final decoded = ImageCompressor.decodeDataUri(audioDataUri);
    if (decoded != null && decoded.isNotEmpty) {
      unawaited(
        sendVoiceMessageWithProgress(
          wavBytes: decoded,
          durationSeconds: durationSeconds,
          waveform: waveform,
        ),
      );
      return;
    }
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
    final decoded = ImageCompressor.decodeDataUri(fileDataUri);
    if (decoded != null && decoded.isNotEmpty) {
      unawaited(
        sendFileWithProgress(
          rawBytes: decoded,
          fileName: fileName,
          mimeType: mimeType,
          replyTo: replyTo,
        ),
      );
      return;
    }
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
    if (_settings.soundEffectsEnabled) {
      _notifications.playChime(urgent: true);
    }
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
      _recomputeUnreadCount();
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
      message:
          '${_gameDetector.loadedGameCount} Windows games loaded (${_gameDetector.databaseSource}).',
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
          displayName:
              displayName.trim().isNotEmpty ? displayName.trim() : 'Partner',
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
    unreadCountNotifier.dispose();
    pendingUploadsNotifier.dispose();
    downloadsNotifier.dispose();
    _ws.dispose();
    _gameDetector.dispose();
    _audioStt.dispose();
    _notifications.dispose();
    super.dispose();
  }
}
