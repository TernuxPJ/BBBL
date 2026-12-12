import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/app_controller.dart';
import '../../core/models/chat_message.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/image_compressor.dart';
import '../../core/utils/text_direction_helper.dart';
import '../../services/audio_stt_service.dart';
import '../../services/ws_service.dart';
import '../../widgets/bbbl_button.dart';
import '../../widgets/bbbl_glass.dart';
import '../../widgets/bbbl_icon.dart';

/// Main real-time chat panel with RTL/LTR auto-direction bubbles, compressed photo sharing,
/// live typing indicator, read receipts, Voice-to-Text dictation, and strict 2-person `room_full` handling.
class ChatPanel extends StatefulWidget {
  const ChatPanel({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  Timer? _typingTimer;
  bool _isTypingSent = false;
  int _lastMsgCount = 0;

  bool _isDictating = false;
  double _dictationLevel = 0.0;
  StreamSubscription<double>? _levelSub;

  @override
  void initState() {
    super.initState();
    _levelSub = widget.controller.audioStt.levelStream.listen((lvl) {
      if (mounted && _isDictating) {
        setState(() => _dictationLevel = lvl);
      }
    });
  }

  @override
  void dispose() {
    _typingTimer?.cancel();
    _levelSub?.cancel();
    _inputFocus.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _onInputChanged(String text) {
    setState(() {});
    if (text.trim().isNotEmpty) {
      if (!_isTypingSent) {
        _isTypingSent = true;
        widget.controller.setTyping(true);
      }
      _typingTimer?.cancel();
      _typingTimer = Timer(const Duration(seconds: 3), () {
        _isTypingSent = false;
        widget.controller.setTyping(false);
      });
    } else if (_isTypingSent) {
      _isTypingSent = false;
      _typingTimer?.cancel();
      widget.controller.setTyping(false);
    }
  }

  void _handleSend() {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    _typingTimer?.cancel();
    if (_isTypingSent) {
      _isTypingSent = false;
      widget.controller.setTyping(false);
    }
    widget.controller.sendMessage(body: text);
    setState(() {});
  }

  Future<void> _pickAndSendPhoto() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    final rawBytes = await File(path).readAsBytes();
    final compressed = ImageCompressor.compressChatPhoto(rawBytes);
    if (compressed == null) {
      widget.controller.showToast(
        title: 'Invalid Image',
        message: 'Could not decode the selected image file.',
        isError: true,
      );
      return;
    }

    final caption = _inputCtrl.text.trim();
    _inputCtrl.clear();
    widget.controller.sendMessage(body: caption, imageData: compressed);
  }

  Future<void> _toggleDictation() async {
    final stt = widget.controller.audioStt;
    final settings = widget.controller.settings;

    if (_isDictating) {
      setState(() => _isDictating = false);
      final res = await stt.stopAndTranscribe(languageCode: settings.sttLanguage, apiKey: settings.sttApiKey);
      if (!mounted) return;
      if (res.success && res.transcript.isNotEmpty) {
        final existing = _inputCtrl.text.trim();
        _inputCtrl.text =
            existing.isEmpty ? res.transcript : '$existing ${res.transcript}';
        _inputCtrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _inputCtrl.text.length),
        );
        setState(() {});
      } else {
        widget.controller.showToast(
          title: 'Voice Dictation',
          message: res.errorMessage ?? 'No speech recognized.',
          isError: !(res.errorMessage ?? '').startsWith('Windows Voice Typing'),
        );
      }
      return;
    }

    // 100% FREE zero-key Persian/English live dictation via Windows 10/11 Neural Voice Typing (Win+H)
    if (settings.sttLanguage == 'fa-IR' && settings.sttApiKey.trim().isEmpty) {
      _inputFocus.requestFocus();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      stt.launchWindowsVoiceTyping();
      widget.controller.showToast(
        title: 'Free Live Voice Typing (Win+H)',
        message: 'Speak now in Persian or English — Windows Voice Typing is active.',
      );
      return;
    }

    final started = await stt.startRecording(deviceId: settings.selectedMicDeviceId);
    if (!mounted) return;
    if (!started) {
      widget.controller.showToast(
        title: 'Microphone Check',
        message: stt.statusDetail,
        isError: true,
      );
      if (stt.health == MicHealthState.permissionDenied) {
        widget.onOpenSettings();
      }
      return;
    }
    setState(() => _isDictating = true);
  }

  void _toggleSttLanguage() {
    final cur = widget.controller.settings;
    final nextLang = cur.sttLanguage == 'en-US' ? 'fa-IR' : 'en-US';
    widget.controller.updateSettings(cur.copyWith(sttLanguage: nextLang));
  }

  void _openPhotoViewer(ChatMessage msg) {
    final bytes = ImageCompressor.decodeDataUri(msg.imageData);
    if (bytes == null) return;
    showBbblAnimatedDialog<void>(
      context: context,
      barrierLabel: 'Photo Viewer',
      builder: (ctx) => Dialog(
        backgroundColor: BbblColors.bg,
        insetPadding: const EdgeInsets.all(28),
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: IconButton(
                onPressed: () => Navigator.of(ctx).pop(),
                style: IconButton.styleFrom(backgroundColor: BbblColors.surfaceElevated),
                icon: const BbblIcon('close', size: 16, color: BbblColors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final msgs = c.messages;
    if (msgs.length != _lastMsgCount) {
      _lastMsgCount = msgs.length;
      _scrollToBottom();
    }

    final connected = c.connectionState == WsConnectionState.connected;
    final inputDir = TextDirectionHelper.detectDirection(_inputCtrl.text);

    return Column(
      children: [
        // Chat Top Bar (Frosted Liquid Glass Chrome)
        Container(
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: const Color(0xC20C111D),
            border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.09))),
          ),
          child: Row(
            children: [
              const BbblIcon('chat', size: 18, color: BbblColors.accentCyan),
              const SizedBox(width: 10),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.friendPresence?.displayName ?? 'Private Room ${c.settings.roomCode}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: BbblColors.textPrimary,
                    ),
                  ),
                  Text(
                    _connectionSubtitle(c),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: connected
                          ? BbblColors.online
                          : (c.connectionState == WsConnectionState.roomFull
                              ? BbblColors.danger
                              : BbblColors.textMuted),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: BbblColors.bg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: BbblColors.borderSubtle),
                ),
                child: Row(
                  children: [
                    const BbblIcon('shield', size: 13, color: BbblColors.accentCyan),
                    const SizedBox(width: 6),
                    Text(
                      '${c.peers.length}/2 Slots',
                      style: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // STRICT 2-PERSON ROOM FULL BANNER
        if (c.roomFullEvent != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: BbblColors.danger.withValues(alpha: 0.14),
              border: const Border(bottom: BorderSide(color: BbblColors.danger)),
            ),
            child: Row(
              children: [
                const BbblIcon('shield', size: 18, color: BbblColors.danger),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Room ${c.roomFullEvent!.roomCode} is Full (Max 2 People)',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: BbblColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.roomFullEvent!.message,
                        style: const TextStyle(fontSize: 12, color: BbblColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: widget.onOpenSettings,
                  style: ElevatedButton.styleFrom(backgroundColor: BbblColors.danger),
                  child: const Text('Switch Room'),
                ),
              ],
            ),
          ),

        // ONBOARDING BANNER IF NO RELAY CONFIGURED
        if (!c.settings.hasRelayUrl)
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 448),
                child: BbblGlassCard(
                  padding: const EdgeInsets.all(26),
                  borderRadius: 18,
                  enableBlur: true,
                  blurSigma: 20,
                  accentBorderColor: BbblColors.primaryBright,
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset(
                        'assets/branding/bbbl_logo.png',
                        width: 68,
                        height: 68,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Connect Your Private BBBL Relay',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Deploy your own free Cloudflare Durable Objects (SQLite) relay in 1 click directly inside Settings, or paste a Relay URL shared by your partner.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: BbblColors.textSecondary,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 18),
                    BbblAnimatedButton(
                      onTap: widget.onOpenSettings,
                      iconName: 'cloud',
                      label: 'Open Relay Setup & Settings',
                      isPrimary: true,
                    ),
                  ],
                ),
                ),
              ),
            ),
          )
        else
          Expanded(
            child: msgs.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        BbblIcon('chat', size: 34, color: BbblColors.border),
                        SizedBox(height: 10),
                        Text(
                          'No messages yet. Say hello!',
                          style: TextStyle(fontSize: 13.5, color: BbblColors.textMuted),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    itemCount: msgs.length,
                    itemBuilder: (ctx, i) => _buildBubble(msgs[i]),
                  ),
          ),

        // TYPING INDICATOR
        if (c.friendIsTyping)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 5),
            child: Text(
              '${c.friendPresence?.displayName ?? 'Partner'} is typing...',
              style: const TextStyle(
                fontSize: 11.5,
                fontStyle: FontStyle.italic,
                color: BbblColors.accentCyan,
              ),
            ),
          ),

        // LIVE DICTATION LEVEL BAR
        if (_isDictating)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            color: BbblColors.danger.withValues(alpha: 0.12),
            child: Row(
              children: [
                const BbblIcon('mic', size: 15, color: BbblColors.danger),
                const SizedBox(width: 10),
                Text(
                  'Listening (${c.settings.sttLanguage})...',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: BbblColors.textPrimary,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: _dictationLevel.clamp(0.08, 1.0),
                      minHeight: 6,
                      backgroundColor: BbblColors.surface,
                      valueColor: const AlwaysStoppedAnimation<Color>(BbblColors.danger),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () {
                    c.audioStt.cancelRecording();
                    setState(() => _isDictating = false);
                  },
                  child: const Text('Cancel', style: TextStyle(color: BbblColors.textSecondary)),
                ),
              ],
            ),
          ),

        // MESSAGE COMPOSER
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          decoration: const BoxDecoration(
            color: BbblColors.surface,
            border: Border(top: BorderSide(color: BbblColors.border)),
          ),
          child: Row(
            children: [
              BbblIconAction(
                tooltip: 'Send Compressed Photo',
                iconName: 'photo',
                onTap: connected ? _pickAndSendPhoto : null,
              ),
              const SizedBox(width: 8),
              // Quick STT Language pill (EN / FA)
              InkWell(
                onTap: _toggleSttLanguage,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  decoration: BoxDecoration(
                    color: BbblColors.bg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: BbblColors.border),
                  ),
                  child: Text(
                    c.settings.sttLanguage == 'fa-IR' ? 'FA' : 'EN',
                    style: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.accentCyan),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              BbblIconAction(
                tooltip: _isDictating
                    ? 'Stop Dictation & Insert Text'
                    : 'Free Voice-to-Text (${c.settings.sttLanguage})',
                iconName: _isDictating ? 'mic_off' : 'mic',
                active: _isDictating,
                activeColor: BbblColors.danger,
                iconColor: BbblColors.accentCyan,
                onTap: _toggleDictation,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Directionality(
                  textDirection: inputDir,
                  child: TextField(
                    controller: _inputCtrl,
                    focusNode: _inputFocus,
                    enabled: connected,
                    style: TextDirectionHelper.adaptiveStyle(
                      _inputCtrl.text,
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      hintText: connected
                          ? 'Write a message (English or فارسی)...'
                          : 'Connect relay in Settings to chat...',
                    ),
                    onChanged: _onInputChanged,
                    onSubmitted: (_) => _handleSend(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              BbblAnimatedButton(
                label: 'Send',
                iconName: 'send',
                compact: true,
                onTap: connected ? _handleSend : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _connectionSubtitle(AppController c) {
    switch (c.connectionState) {
      case WsConnectionState.connected:
        return 'Connected • Live SQLite Durable Object Sync';
      case WsConnectionState.connecting:
        return 'Connecting to relay...';
      case WsConnectionState.roomFull:
        return 'Blocked • Room is full (2/2)';
      case WsConnectionState.error:
        return 'Reconnecting to relay...';
      case WsConnectionState.disconnected:
        return c.settings.hasRelayUrl ? 'Disconnected' : 'Relay not configured';
    }
  }

  Widget _buildBubble(ChatMessage msg) {
    final isMe = msg.senderId == widget.controller.settings.userId;
    final dir = TextDirectionHelper.detectDirection(msg.body);
    final imgBytes = msg.hasImage ? ImageCompressor.decodeDataUri(msg.imageData) : null;
    final readByOther = isMe && msg.isReadByOther(widget.controller.settings.userId);

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: isMe ? BbblColors.primary.withValues(alpha: 0.22) : BbblColors.surfaceElevated,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(isMe ? 14 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 14),
          ),
          border: Border.all(
            color: isMe
                ? BbblColors.primaryBright.withValues(alpha: 0.45)
                : BbblColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isMe)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  msg.senderName,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: BbblColors.accentCyan,
                  ),
                ),
              ),
            if (imgBytes != null)
              Padding(
                padding: EdgeInsets.only(bottom: msg.hasText ? 8 : 4),
                child: GestureDetector(
                  onTap: () => _openPhotoViewer(msg),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
                      child: Image.memory(imgBytes, fit: BoxFit.cover, gaplessPlayback: true),
                    ),
                  ),
                ),
              ),
            if (msg.hasText)
              Directionality(
                textDirection: dir,
                child: SelectableText(
                  msg.body,
                  style: TextDirectionHelper.adaptiveStyle(msg.body, fontSize: 13.5),
                ),
              ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  BbblFormatters.formatMessageTime(msg.timestamp),
                  style: BbblTheme.monoStyle(fontSize: 10, color: BbblColors.textMuted),
                ),
                if (isMe) ...[
                  const SizedBox(width: 5),
                  BbblIcon(
                    readByOther ? 'check_double' : 'check',
                    size: 13,
                    color: readByOther ? BbblColors.accentCyan : BbblColors.textMuted,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
