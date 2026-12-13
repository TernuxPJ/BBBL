import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/app_controller.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/models/chat_message.dart';
import '../../core/models/proxy_config.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/image_compressor.dart';
import '../../core/utils/text_direction_helper.dart';
import '../../services/audio_stt_service.dart';
import '../../services/native_overlay_service.dart';
import '../../services/ws_service.dart';
import '../../widgets/apple_emoji.dart';
import '../../widgets/bbbl_avatar.dart';
import '../../widgets/bbbl_button.dart';
import '../../widgets/bbbl_icon.dart';

/// Monochrome Black & White Discord/Telegram-style desktop chat panel.
/// Includes: text, photos, native WAV voice messages, Edit, Delete, Reply,
/// Reactions, Copy, Pin, Search, and instant Proxy quick-access.
class ChatPanel extends StatefulWidget {
  const ChatPanel({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    required this.onOpenProxy,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenProxy;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final AppleEmojiTextEditingController _inputCtrl =
      AppleEmojiTextEditingController();
  final ScrollController _inputScrollCtrl = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _inputFocus = FocusNode();

  Uint8List? _stagedImageBytes;
  String _stagedImageName = 'photo.jpg';

  ChatMessage? _replyingTo;
  ChatMessage? _editingMessage;
  bool _searchOpen = false;
  String _searchQuery = '';

  bool _isRecordingVoice = false;
  final ValueNotifier<int> _recordSecondsNotifier = ValueNotifier<int>(0);
  final ValueNotifier<List<double>> _liveBarsNotifier =
      ValueNotifier<List<double>>(List<double>.filled(24, 0.16));
  Timer? _recordTicker;
  StreamSubscription<double>? _levelSub;
  StreamSubscription<VoicePlaybackState>? _playbackSub;
  StreamSubscription<List<String>>? _dropSub;
  final ValueNotifier<VoicePlaybackState> _playbackNotifier = ValueNotifier<VoicePlaybackState>(const VoicePlaybackState());

  Timer? _typingStopTimer;
  bool _sentTypingTrue = false;
  int _lastMsgCount = 0;
  bool _showJumpToBottom = false;

  @override
  void initState() {
    super.initState();
    _playbackNotifier.value = widget.controller.audioStt.playbackState;
    _levelSub = widget.controller.audioStt.levelStream.listen((lvl) {
      if (mounted && _isRecordingVoice) {
        final next = List<double>.from(_liveBarsNotifier.value);
        if (next.length >= 24) next.removeAt(0);
        next.add(lvl.clamp(0.14, 1.0));
        _liveBarsNotifier.value = next;
      }
    });
    _scrollCtrl.addListener(_onScrollChanged);
    _playbackSub = widget.controller.audioStt.playbackStream.listen((st) {
      if (mounted) _playbackNotifier.value = st;
    });
    _dropSub = NativeOverlayService.droppedFilesStream.listen((paths) {
      if (mounted) _handleExternalFilePaths(paths);
    });
  }

  @override
  void dispose() {
    _levelSub?.cancel();
    _playbackSub?.cancel();
    _dropSub?.cancel();
    _playbackNotifier.dispose();
    _recordSecondsNotifier.dispose();
    _liveBarsNotifier.dispose();
    _recordTicker?.cancel();
    _typingStopTimer?.cancel();
    _inputCtrl.dispose();
    _inputScrollCtrl.dispose();
    _searchCtrl.dispose();
    _scrollCtrl.removeListener(_onScrollChanged);
    _scrollCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool animate = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      if (animate && _scrollCtrl.position.pixels > 40) {
        _scrollCtrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        );
      } else {
        _scrollCtrl.jumpTo(0.0);
      }
    });
  }

  void _onInputChanged(String val) {
    if (_editingMessage != null) return;
    if (val.trim().isNotEmpty) {
      if (!_sentTypingTrue) {
        _sentTypingTrue = true;
        widget.controller.setTyping(true);
      }
      _typingStopTimer?.cancel();
      _typingStopTimer = Timer(const Duration(seconds: 2), () {
        _sentTypingTrue = false;
        widget.controller.setTyping(false);
      });
    } else if (_sentTypingTrue) {
      _sentTypingTrue = false;
      widget.controller.setTyping(false);
    }
  }

  void _startReply(ChatMessage msg) {
    setState(() {
      _editingMessage = null;
      _replyingTo = msg;
    });
    _inputFocus.requestFocus();
  }

  void _startEdit(ChatMessage msg) {
    if (!msg.hasText || msg.hasAudio || msg.hasFile) return;
    setState(() {
      _replyingTo = null;
      _editingMessage = msg;
      _inputCtrl.text = msg.body;
      _inputCtrl.selection = TextSelection.collapsed(offset: msg.body.length);
    });
    _inputFocus.requestFocus();
  }

  void _cancelComposerMode() {
    setState(() {
      _replyingTo = null;
      if (_editingMessage != null) {
        _editingMessage = null;
        _inputCtrl.clear();
      }
    });
  }

  Future<void> _sendMessage() async {
    final text = _inputCtrl.text.trim();

    if (_editingMessage != null) {
      final target = _editingMessage!;
      if (text.isEmpty) return;
      _inputCtrl.clear();
      setState(() => _editingMessage = null);
      widget.controller.editMessage(messageId: target.id, body: text);
      _inputFocus.requestFocus();
      return;
    }

    if (text.isEmpty && _stagedImageBytes == null) return;

    final stagedBytes = _stagedImageBytes;
    final stagedName = _stagedImageName;
    final reply = _replyingTo;
    _inputCtrl.clear();
    setState(() {
      _stagedImageBytes = null;
      _stagedImageName = 'photo.jpg';
      _replyingTo = null;
    });
    _sentTypingTrue = false;
    widget.controller.setTyping(false);
    if (stagedBytes != null) {
      unawaited(
        widget.controller.sendImageWithProgress(
          rawBytes: stagedBytes,
          fileName: stagedName,
          caption: text,
          replyTo: reply,
        ),
      );
    } else {
      widget.controller.sendMessage(
        body: text,
        replyTo: reply,
      );
    }
    _scrollToBottom();
    _inputFocus.requestFocus();
  }

  Future<void> _pickPhoto() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;
      final paths = result.files.map((f) => f.path).whereType<String>().toList();
      if (paths.isEmpty) return;
      await _handleExternalFilePaths(paths);
    } catch (e) {
      widget.controller.showToast(
        title: 'Photo Picker Error',
        message: '$e',
        isError: true,
      );
    }
  }

  static const int _maxFileBytes = BbblConstants.maxMediaUploadBytes; // 10 MB chunked upload limit

  static String _guessMimeType(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final ext = (dot >= 0 && dot < fileName.length - 1)
        ? fileName.substring(dot + 1).toLowerCase()
        : '';
    return switch (ext) {
      'pdf' => 'application/pdf',
      'txt' || 'log' || 'md' => 'text/plain',
      'csv' => 'text/csv',
      'json' => 'application/json',
      'xml' => 'application/xml',
      'zip' => 'application/zip',
      'rar' => 'application/vnd.rar',
      '7z' => 'application/x-7z-compressed',
      'gz' || 'tar' => 'application/gzip',
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'svg' => 'image/svg+xml',
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'ogg' => 'audio/ogg',
      'mp4' => 'video/mp4',
      'doc' => 'application/msword',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xls' => 'application/vnd.ms-excel',
      'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'ppt' => 'application/vnd.ms-powerpoint',
      'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      _ => 'application/octet-stream',
    };
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;
      final paths = result.files.map((f) => f.path).whereType<String>().toList();
      if (paths.isEmpty) return;
      await _handleExternalFilePaths(paths);
    } catch (e) {
      widget.controller.showToast(
        title: 'File Picker Error',
        message: '$e',
        isError: true,
      );
    }
  }

  static bool _isImageExtension(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot >= fileName.length - 1) return false;
    final ext = fileName.substring(dot + 1).toLowerCase();
    return const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'}.contains(ext);
  }

  Future<void> _stagePhotoBytes(
    Uint8List rawBytes, {
    String fileName = 'photo.jpg',
    String toastTitle = 'Photo Ready',
  }) async {
    final compressed = await ImageCompressor.compressChatPhotoBytesAsync(rawBytes);
    if (!mounted) return;
    if (compressed == null) {
      widget.controller.showToast(
        title: 'Image Error',
        message: 'Could not decode or compress the image.',
        isError: true,
      );
      return;
    }
    setState(() {
      _stagedImageBytes = compressed;
      _stagedImageName = fileName;
    });
    _inputFocus.requestFocus();
    widget.controller.showToast(
      title: toastTitle,
      message: 'Press Enter or Send to share, or add a caption.',
    );
  }

  Future<void> _handleExternalFilePaths(List<String> rawPaths) async {
    if (rawPaths.isEmpty) return;
    final validFiles = <File>[];
    for (final p in rawPaths) {
      final f = File(p);
      if (f.existsSync()) {
        validFiles.add(f);
      }
    }
    if (validFiles.isEmpty) return;

    // Single dropped/pasted/picked image -> stage in composer preview tray for optional caption
    if (validFiles.length == 1 && _isImageExtension(validFiles.first.path)) {
      try {
        final fileName = validFiles.first.path.split(Platform.pathSeparator).last;
        final bytes = await validFiles.first.readAsBytes();
        if (!mounted) return;
        await _stagePhotoBytes(bytes, fileName: fileName, toastTitle: 'Photo Attached');
      } catch (e) {
        widget.controller.showToast(
          title: 'Image Error',
          message: '$e',
          isError: true,
        );
      }
      return;
    }

    // Multiple images or any files -> stream each with live upload progress bubble
    var sentCount = 0;
    final reply = _replyingTo;
    if (reply != null) {
      setState(() => _replyingTo = null);
    }
    for (final file in validFiles) {
      try {
        final fileName = file.path.split(Platform.pathSeparator).last;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;

        if (_isImageExtension(fileName)) {
          unawaited(
            widget.controller.sendImageWithProgress(
              rawBytes: bytes,
              fileName: fileName,
              replyTo: sentCount == 0 ? reply : null,
            ),
          );
          sentCount++;
          continue;
        }

        if (bytes.length > _maxFileBytes) {
          widget.controller.showToast(
            title: 'File Too Large',
            message:
                '$fileName exceeds 10 MB (${BbblFormatters.formatBytes(bytes.length)}).',
            isError: true,
          );
          continue;
        }

        final mime = _guessMimeType(fileName);
        unawaited(
          widget.controller.sendFileWithProgress(
            rawBytes: bytes,
            fileName: fileName,
            mimeType: mime,
            replyTo: sentCount == 0 ? reply : null,
          ),
        );
        sentCount++;
      } catch (e) {
        widget.controller.showToast(
          title: 'Attachment Error',
          message: '$e',
          isError: true,
        );
      }
    }
    if (sentCount > 0) {
      _scrollToBottom();
    }
  }

  Future<void> _handlePaste({required bool fallbackToTextField}) async {
    final payload = await NativeOverlayService.readClipboard();
    if (!mounted) return;

    if (payload.type == 'image' && payload.imageBytes != null) {
      await _stagePhotoBytes(
        payload.imageBytes!,
        fileName: 'pasted_image_${DateTime.now().millisecondsSinceEpoch}.jpg',
        toastTitle: 'Image Pasted',
      );
      return;
    }

    if (payload.type == 'files' && payload.filePaths.isNotEmpty) {
      await _handleExternalFilePaths(payload.filePaths);
      return;
    }

    if (fallbackToTextField) {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final pasted = clip?.text;
      if (pasted != null && pasted.isNotEmpty && mounted) {
        final text = _inputCtrl.text;
        final sel = _inputCtrl.selection;
        final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
        final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
        final next = text.replaceRange(start, end, pasted);
        _inputCtrl.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: start + pasted.length),
        );
        _onInputChanged(next);
      }
    }
  }

  Future<void> _startVoiceRecord() async {
    final stt = widget.controller.audioStt;
    final settings = widget.controller.settings;

    final started = await stt.startRecording(deviceId: settings.selectedMicDeviceId);
    if (!mounted) return;
    if (!started) {
      widget.controller.showToast(
        title: 'Microphone Unavailable',
        message: stt.statusDetail,
        isError: true,
      );
      if (stt.health == MicHealthState.permissionDenied) {
        widget.onOpenSettings();
      }
      return;
    }

    _recordTicker?.cancel();
    _recordSecondsNotifier.value = 0;
    _liveBarsNotifier.value = List<double>.filled(24, 0.16);
    setState(() {
      _isRecordingVoice = true;
    });
    _recordTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_isRecordingVoice) return;
      final next = _recordSecondsNotifier.value + 1;
      _recordSecondsNotifier.value = next;
      if (next >= 59) {
        unawaited(_finishAndSendVoiceRecord());
      }
    });
  }

  void _cancelVoiceRecord() {
    _recordTicker?.cancel();
    widget.controller.audioStt.cancelRecording();
    _recordSecondsNotifier.value = 0;
    setState(() {
      _isRecordingVoice = false;
    });
  }

  Future<void> _finishAndSendVoiceRecord() async {
    _recordTicker?.cancel();
    final reply = _replyingTo;
    setState(() {
      _isRecordingVoice = false;
      _replyingTo = null;
    });
    _recordSecondsNotifier.value = 0;

    final res = await widget.controller.audioStt.stopRecordingAsVoiceNoteAsync();
    if (!mounted) return;
    if (!res.success || res.wavBytes == null) {
      widget.controller.showToast(
        title: 'Voice Message',
        message: res.errorMessage ?? 'Could not record voice message.',
        isError: true,
      );
      return;
    }
    unawaited(
      widget.controller.sendVoiceMessageWithProgress(
        wavBytes: res.wavBytes!,
        durationSeconds: res.durationSeconds,
        waveform: res.waveform,
        replyTo: reply,
      ),
    );
    _scrollToBottom();
  }

  void _insertEmojiIntoComposer(String emoji) {
    final text = _inputCtrl.text;
    final sel = _inputCtrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final next = text.replaceRange(start, end, emoji);
    _inputCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    _onInputChanged(next);
    _inputFocus.requestFocus();
  }

  void _openComposerEmojiPicker() {
    showAppleEmojiPicker(
      context,
      title: 'Insert Apple Emoji',
      onSelected: _insertEmojiIntoComposer,
    );
  }

  void _openReactionEmojiPicker(ChatMessage msg) {
    showAppleEmojiPicker(
      context,
      title: 'Add Reaction',
      onSelected: (emoji) => widget.controller.reactMessage(
        messageId: msg.id,
        emoji: emoji,
      ),
    );
  }

  void _copyMessage(ChatMessage msg) {
    final text = msg.hasText ? msg.body : msg.previewText;
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    widget.controller.showToast(title: 'Copied', message: 'Message copied to clipboard.');
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients) return;
    final distFromBottom = _scrollCtrl.position.pixels;
    widget.controller.setChatAtBottom(distFromBottom <= 80);
    final shouldShow = distFromBottom > 240;
    if (shouldShow != _showJumpToBottom) {
      setState(() => _showJumpToBottom = shouldShow);
    }
  }

  Future<void> _downloadMedia(ChatMessage msg) async {
    try {
      final dl = await widget.controller.downloadMediaForMessage(msg);
      final bytes = dl?.bytes;
      if (bytes == null || bytes.isEmpty) {
        widget.controller.showToast(
          title: 'Download Error',
          message: dl?.errorMessage ?? 'Could not download attachment.',
          isError: true,
        );
        return;
      }
      final isAudio = msg.hasAudio;
      final isFile = msg.hasFile;
      final defaultName = isAudio
          ? 'BBBL_voice_${msg.timestamp.millisecondsSinceEpoch}.wav'
          : (isFile
              ? (msg.fileName.isNotEmpty
                  ? msg.fileName
                  : 'BBBL_file_${msg.timestamp.millisecondsSinceEpoch}')
              : 'BBBL_photo_${msg.timestamp.millisecondsSinceEpoch}.jpg');

      final savePath = await FilePicker.platform.saveFile(
        dialogTitle: isAudio
            ? 'Save Voice Message'
            : (isFile ? 'Save File' : 'Save Photo'),
        fileName: defaultName,
      );
      if (savePath == null || savePath.trim().isEmpty) return;
      await File(savePath).writeAsBytes(bytes, flush: true);
      widget.controller.showToast(
        title: isAudio ? 'Voice Saved' : (isFile ? 'File Saved' : 'Photo Saved'),
        message: 'Saved to $savePath',
      );
    } catch (e) {
      widget.controller.showToast(
        title: 'Save Error',
        message: '$e',
        isError: true,
      );
    }
  }

  Future<void> _togglePlayVoiceForMessage(ChatMessage msg) async {
    if (msg.isMediaRef) {
      final dl = await widget.controller.downloadMediaForMessage(msg);
      final bytes = dl?.bytes;
      if (bytes == null || bytes.length < 44) return;
      widget.controller.audioStt.togglePlayVoiceNoteBytes(
        messageId: msg.id,
        wavBytes: bytes,
        durationSeconds: msg.audioDurationSeconds,
      );
      return;
    }
    if (msg.imageData == null || msg.imageData!.isEmpty) return;
    widget.controller.audioStt.togglePlayVoiceNote(
      messageId: msg.id,
      dataUri: msg.imageData!,
      durationSeconds: msg.audioDurationSeconds,
    );
  }

  Future<void> _seekVoiceForMessage(ChatMessage msg, double fraction) async {
    Uint8List? bytes;
    if (msg.isMediaRef) {
      final dl = await widget.controller.downloadMediaForMessage(msg);
      bytes = dl?.bytes;
    }
    widget.controller.audioStt.seekVoiceNote(
      messageId: msg.id,
      fraction: fraction,
      wavBytes: bytes,
      dataUri: msg.isMediaRef ? null : msg.imageData,
      durationSeconds: msg.audioDurationSeconds,
    );
  }

  Future<void> _exportChat({required bool asJson}) async {
    try {
      final ext = asJson ? 'json' : 'txt';
      final room = widget.controller.settings.roomCode;
      final savePath = await FilePicker.platform.saveFile(
        dialogTitle: 'Export Chat History',
        fileName: 'BBBL_${room}_chat.$ext',
      );
      if (savePath == null || savePath.trim().isEmpty) return;
      final content = asJson
          ? widget.controller.buildChatExportJson()
          : widget.controller.buildChatExportText();
      await File(savePath).writeAsString(content);
      widget.controller.showToast(
        title: 'Chat Exported',
        message: 'Saved ${widget.controller.messages.length} messages to $savePath',
      );
    } catch (e) {
      widget.controller.showToast(
        title: 'Export Error',
        message: '$e',
        isError: true,
      );
    }
  }

  Future<void> _confirmClearChat({required bool forEveryone}) async {
    final confirmed = await showBbblAnimatedDialog<bool>(
      context: context,
      barrierLabel: 'Clear chat',
      builder: (ctx) => AlertDialog(
        title: Text(forEveryone ? 'Clear chat for everyone?' : 'Clear chat for me?'),
        content: Text(
          forEveryone
              ? 'This permanently deletes all messages for both people in this room.'
              : 'This hides all current messages only on your device. Your partner keeps their copy.',
          style: const TextStyle(fontSize: 13, color: BbblColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: forEveryone ? BbblColors.danger : Colors.white,
              foregroundColor: forEveryone ? Colors.white : BbblColors.bg,
            ),
            child: Text(forEveryone ? 'Clear for Everyone' : 'Clear for Me'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (forEveryone) {
      widget.controller.clearRoomHistory();
    } else {
      await widget.controller.clearChatForMe();
    }
  }

  void _confirmDeleteMessage(ChatMessage msg) {
    final isMe = msg.senderId == widget.controller.settings.userId;
    final partnerName = widget.controller.friendPresence?.displayName ?? 'Partner';
    bool deleteForEveryone = isMe;

    showBbblAnimatedDialog<void>(
      context: context,
      barrierLabel: 'Delete message',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: Text(
            msg.hasAudio
                ? 'Delete voice message?'
                : (msg.hasFile
                    ? 'Delete file?'
                    : (msg.hasImage ? 'Delete photo?' : 'Delete message?')),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isMe
                    ? 'Choose whether to delete this message only for you (one-sided) or for both people (two-sided).'
                    : 'This will remove the message only for you (one-sided). $partnerName will still see it.',
                style: const TextStyle(fontSize: 13, color: BbblColors.textSecondary, height: 1.45),
              ),
              if (isMe) ...[
                const SizedBox(height: 12),
                InkWell(
                  onTap: () => setModalState(() => deleteForEveryone = !deleteForEveryone),
                  borderRadius: BorderRadius.circular(8),
                  splashFactory: NoSplash.splashFactory,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: Checkbox(
                            value: deleteForEveryone,
                            onChanged: (v) => setModalState(() => deleteForEveryone = v ?? false),
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Also delete for $partnerName (Two-sided)',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: BbblColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                if (isMe && deleteForEveryone) {
                  widget.controller.deleteMessage(msg.id);
                } else {
                  widget.controller.deleteMessageForMe(msg.id);
                }
                Navigator.of(ctx).pop();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: BbblColors.danger,
                foregroundColor: Colors.white,
              ),
              child: Text(isMe && deleteForEveryone ? 'Delete for Both' : 'Delete for Me'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMessageContextMenu(ChatMessage msg, Offset globalPos) async {
    final isMe = msg.senderId == widget.controller.settings.userId;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(globalPos.dx, globalPos.dy, globalPos.dx + 1, globalPos.dy + 1),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          height: 36,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ...BbblConstants.quickReactions.map((emoji) {
                return InkWell(
                  onTap: () {
                    Navigator.of(context).pop('react:$emoji');
                  },
                  borderRadius: BorderRadius.circular(6),
                  splashFactory: NoSplash.splashFactory,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                    child: AppleEmoji(emoji, size: 19),
                  ),
                );
              }),
              InkWell(
                onTap: () => Navigator.of(context).pop('react_picker'),
                borderRadius: BorderRadius.circular(6),
                splashFactory: NoSplash.splashFactory,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Icon(Icons.add_reaction_outlined, size: 17, color: BbblColors.textSecondary),
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(height: 1),
        const PopupMenuItem(value: 'reply', child: Text('Reply')),
        if (msg.hasText) const PopupMenuItem(value: 'copy', child: Text('Copy text')),
        if (msg.hasImage) const PopupMenuItem(value: 'download', child: Text('Download photo')),
        if (msg.hasFile) const PopupMenuItem(value: 'download', child: Text('Download file')),
        if (msg.hasAudio) const PopupMenuItem(value: 'download', child: Text('Download voice (.wav)')),
        if (isMe && msg.hasText && !msg.hasAudio && !msg.hasFile)
          const PopupMenuItem(value: 'edit', child: Text('Edit message')),
        PopupMenuItem(value: 'pin', child: Text(msg.pinned ? 'Unpin message' : 'Pin message')),
        const PopupMenuItem(
          value: 'delete',
          child: Text('Delete message', style: TextStyle(color: BbblColors.danger)),
        ),
      ],
    );

    if (selected == null) return;
    if (selected == 'react_picker') {
      _openReactionEmojiPicker(msg);
    } else if (selected.startsWith('react:')) {
      widget.controller.reactMessage(messageId: msg.id, emoji: selected.substring(6));
    } else if (selected == 'reply') {
      _startReply(msg);
    } else if (selected == 'copy') {
      _copyMessage(msg);
    } else if (selected == 'download') {
      await _downloadMedia(msg);
    } else if (selected == 'edit') {
      _startEdit(msg);
    } else if (selected == 'pin') {
      widget.controller.pinMessage(messageId: msg.id, pinned: !msg.pinned);
    } else if (selected == 'delete') {
      _confirmDeleteMessage(msg);
    }
  }

  Future<void> _openPhotoViewer(ChatMessage msg) async {
    Uint8List? bytes;
    if (msg.isMediaRef) {
      final dl = await widget.controller.downloadMediaForMessage(msg);
      bytes = dl?.bytes;
    } else {
      bytes = ImageCompressor.decodeDataUri(msg.imageData);
    }
    if (bytes == null || !mounted) return;
    final photoBytes = bytes;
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
                child: Image.memory(photoBytes, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Download Photo',
                    onPressed: () => _downloadMedia(msg),
                    style: IconButton.styleFrom(backgroundColor: BbblColors.surfaceElevated),
                    icon: const Icon(Icons.download_rounded, size: 18, color: BbblColors.textPrimary),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: IconButton.styleFrom(backgroundColor: BbblColors.surfaceElevated),
                    icon: const BbblIcon('close', size: 17, color: BbblColors.textPrimary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final friend = c.friendPresence;
    final allMessages = c.messages;
    final pinnedMsg = allMessages.cast<ChatMessage?>().lastWhere(
          (m) => m != null && m.pinned,
          orElse: () => null,
        );

    final query = _searchQuery.trim().toLowerCase();
    final visibleMessages = query.isEmpty
        ? allMessages
        : allMessages
            .where((m) =>
                m.body.toLowerCase().contains(query) ||
                m.senderName.toLowerCase().contains(query))
            .toList();

    if (allMessages.length != _lastMsgCount) {
      final addedNew = allMessages.length > _lastMsgCount;
      final newestIsMe = allMessages.isNotEmpty && allMessages.last.senderId == c.settings.userId;
      final nearBottom = !_scrollCtrl.hasClients || _scrollCtrl.position.pixels < 140;
      _lastMsgCount = allMessages.length;
      if (addedNew && query.isEmpty && (nearBottom || newestIsMe)) {
        _scrollToBottom(animate: true);
      }
    }

    final proxy = c.settings.proxySettings;
    final proxyActive = proxy.mode != ProxyMode.disabled;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): () =>
            _handlePaste(fallbackToTextField: false),
      },
      child: ColoredBox(
      color: BbblColors.bg,
      child: Column(
        children: [
          // Top Discord-style Header
          Container(
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: const BoxDecoration(
              color: BbblColors.surface,
              border: Border(bottom: BorderSide(color: BbblColors.borderSubtle)),
            ),
            child: Row(
              children: [
                if (friend != null) ...[
                  BbblAvatar(
                    displayName: friend.displayName,
                    avatarData: friend.avatarData,
                    status: friend.status,
                    size: 28,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    friend.displayName,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: BbblColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '· ${friend.status.label}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: BbblColors.textMuted,
                    ),
                  ),
                ] else
                  Text(
                    '# ${c.settings.roomCode}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: BbblColors.textPrimary,
                    ),
                  ),
                const Spacer(),
                if (c.friendIsTyping)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Text(
                      '${friend?.displayName ?? 'Partner'} is typing...',
                      style: const TextStyle(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        color: BbblColors.textSecondary,
                      ),
                    ),
                  ),
                // Quick Telegram-style Proxy Button
                InkWell(
                  onTap: widget.onOpenProxy,
                  borderRadius: BorderRadius.circular(7),
                  splashFactory: NoSplash.splashFactory,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: proxyActive ? Colors.white : BbblColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: proxyActive ? Colors.white : BbblColors.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        BbblIcon(
                          'shield',
                          size: 13,
                          color: proxyActive ? BbblColors.bg : BbblColors.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          proxyActive
                              ? (proxy.mode == ProxyMode.system
                                  ? 'System Proxy'
                                  : (proxy.activeProxy?.type.label ?? 'Proxy'))
                              : 'Proxy',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: proxyActive ? BbblColors.bg : BbblColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Search messages',
                  onPressed: () {
                    setState(() {
                      _searchOpen = !_searchOpen;
                      if (!_searchOpen) {
                        _searchQuery = '';
                        _searchCtrl.clear();
                      }
                    });
                  },
                  icon: Icon(
                    _searchOpen ? Icons.close : Icons.search,
                    size: 18,
                    color: _searchOpen ? Colors.white : BbblColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 4),
                _connectionPill(c.connectionState),
                const SizedBox(width: 2),
                PopupMenuButton<String>(
                  tooltip: 'Chat options',
                  icon: const Icon(Icons.more_vert, size: 18, color: BbblColors.textSecondary),
                  onSelected: (action) {
                    if (action == 'export_txt') _exportChat(asJson: false);
                    if (action == 'export_json') _exportChat(asJson: true);
                    if (action == 'clear_me') _confirmClearChat(forEveryone: false);
                    if (action == 'clear_both') _confirmClearChat(forEveryone: true);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'export_txt', child: Text('Export chat (.txt)')),
                    PopupMenuItem(value: 'export_json', child: Text('Export chat (.json)')),
                    PopupMenuDivider(height: 1),
                    PopupMenuItem(value: 'clear_me', child: Text('Clear chat for me (One-sided)')),
                    PopupMenuItem(
                      value: 'clear_both',
                      child: Text('Clear room for both (Two-sided)', style: TextStyle(color: BbblColors.danger)),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Live Search Bar
          if (_searchOpen)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              decoration: const BoxDecoration(
                color: BbblColors.surface,
                border: Border(bottom: BorderSide(color: BbblColors.borderSubtle)),
              ),
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (v) => setState(() => _searchQuery = v),
                style: const TextStyle(fontSize: 13, color: BbblColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search messages in ${c.settings.roomCode}...',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 17, color: BbblColors.textMuted),
                  suffixText: _searchQuery.isNotEmpty ? '${visibleMessages.length} found' : null,
                  suffixStyle: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.textMuted),
                ),
              ),
            ),

          // Pinned Message Banner
          if (pinnedMsg != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              decoration: const BoxDecoration(
                color: BbblColors.surfaceElevated,
                border: Border(bottom: BorderSide(color: BbblColors.borderSubtle)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.push_pin, size: 14, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${pinnedMsg.senderName}: ${pinnedMsg.previewText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => c.pinMessage(messageId: pinnedMsg.id, pinned: false),
                    splashFactory: NoSplash.splashFactory,
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: BbblIcon('close', size: 13, color: BbblColors.textMuted),
                    ),
                  ),
                ],
              ),
            ),

          // Room Full Banner
          if (c.roomFullEvent != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0x28EF4444),
                border: Border(bottom: BorderSide(color: BbblColors.danger)),
              ),
              child: Row(
                children: [
                  const BbblIcon('shield', size: 16, color: BbblColors.danger),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      c.roomFullEvent!.message,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onOpenSettings,
                    child: const Text('Change Room'),
                  ),
                ],
              ),
            ),

          // Main Message Feed
          Expanded(
            child: !c.settings.hasRelayUrl
                ? _buildOnboardingEmptyState()
                : visibleMessages.isEmpty
                    ? Center(
                        child: Text(
                          query.isNotEmpty
                              ? 'No messages matching "$query".'
                              : 'No messages yet — send a text, photo, file, or voice note (Drag & Drop or Ctrl+V).',
                          style: const TextStyle(
                            fontSize: 13,
                            color: BbblColors.textMuted,
                          ),
                        ),
                      )
                    : Stack(
                        children: [
                          ListView.builder(
                              key: const PageStorageKey<String>('bbbl_chat_feed'),
                              controller: _scrollCtrl,
                              reverse: true,
                              physics: const ClampingScrollPhysics(),
                              cacheExtent: 480,
                              addRepaintBoundaries: true,
                              addAutomaticKeepAlives: false,
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                              itemCount: visibleMessages.length,
                              itemBuilder: (ctx, idx) {
                                final msgIdx = visibleMessages.length - 1 - idx;
                                final msg = visibleMessages[msgIdx];
                                final prev = msgIdx > 0 ? visibleMessages[msgIdx - 1] : null;
                                final msgDay = msg.timestamp.toLocal();
                                final prevDay = prev?.timestamp.toLocal();
                                final showDateHeader = prevDay == null ||
                                    msgDay.year != prevDay.year ||
                                    msgDay.month != prevDay.month ||
                                    msgDay.day != prevDay.day;
                                final grouped = !showDateHeader &&
                                    prev != null &&
                                    prev.senderId == msg.senderId &&
                                    !msg.hasReply &&
                                    msg.timestamp.difference(prev.timestamp).inMinutes < 5;

                                final row = RepaintBoundary(
                                  key: ValueKey<String>('rb_${msg.id}'),
                                  child: _DiscordMessageRow(
                                  key: ValueKey<String>(msg.id),
                                  msg: msg,
                                  isMe: msg.senderId == c.settings.userId,
                                  myUserId: c.settings.userId,
                                  grouped: grouped,
                                  avatarData: msg.senderId == c.settings.userId
                                      ? c.settings.avatarData
                                      : friend?.avatarData,
                                  playbackNotifier: _playbackNotifier,
                                  downloadsNotifier: c.downloadsNotifier,
                                  onToggleVoice: () => _togglePlayVoiceForMessage(msg),
                                  onSeekVoice: (frac) => _seekVoiceForMessage(msg, frac),
                                  onCycleSpeed: () => c.audioStt.cyclePlaybackSpeed(),
                                  onDownloadMedia: () => _downloadMedia(msg),
                                  onOpenMedia: () => c.openDownloadedMedia(msg),
                                  onShowInFolder: () => c.showMediaInFolder(msg),
                                  onFetchMedia: () => c.downloadMediaForMessage(msg),
                                  onOpenPhoto: () => _openPhotoViewer(msg),
                                  onReply: () => _startReply(msg),
                                  onEdit: () => _startEdit(msg),
                                  onCopy: () => _copyMessage(msg),
                                  onPin: () => c.pinMessage(messageId: msg.id, pinned: !msg.pinned),
                                  onDelete: () => _confirmDeleteMessage(msg),
                                  onReact: (emoji) => c.reactMessage(messageId: msg.id, emoji: emoji),
                                  onPickReaction: () => _openReactionEmojiPicker(msg),
                                  onContextMenu: (pos) => _showMessageContextMenu(msg, pos),
                                ),
                                );

                                if (!showDateHeader) return row;
                                return Column(
                                  key: ValueKey<String>('day_${msg.id}'),
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _buildDateSeparator(msgDay),
                                    row,
                                  ],
                                );
                              },
                            ),
                          if (_showJumpToBottom)
                            Positioned(
                              right: 18,
                              bottom: 14,
                              child: Material(
                                color: BbblColors.surfaceElevated,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                  side: const BorderSide(color: BbblColors.border),
                                ),
                                child: InkWell(
                                  onTap: () => _scrollToBottom(animate: true),
                                  borderRadius: BorderRadius.circular(20),
                                  splashFactory: NoSplash.splashFactory,
                                  child: const Padding(
                                    padding: EdgeInsets.all(9),
                                    child: Icon(
                                      Icons.arrow_downward_rounded,
                                      size: 18,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
          ),

          // Live Optimistic Upload Progress Bubbles (Voice, Images, Files)
          ValueListenableBuilder<List<PendingMediaUpload>>(
            valueListenable: c.pendingUploadsNotifier,
            builder: (context, pendingList, _) {
              if (pendingList.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: pendingList.map((u) {
                    return _PendingUploadCard(
                      upload: u,
                      onCancel: () => c.cancelMediaUpload(u.clientId),
                      onRetry: () => c.retryMediaUpload(u.clientId),
                    );
                  }).toList(),
                ),
              );
            },
          ),

          // Reply / Edit Banner above Composer
          if (_replyingTo != null || _editingMessage != null)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: BbblColors.surfaceElevated,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: BbblColors.border),
              ),
              child: Row(
                children: [
                  Icon(
                    _editingMessage != null ? Icons.edit : Icons.reply,
                    size: 14,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _editingMessage != null
                              ? 'Editing message'
                              : 'Replying to ${_replyingTo!.senderName}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        AppleEmojiText(
                          _editingMessage != null
                              ? _editingMessage!.body
                              : _replyingTo!.previewText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextDirectionHelper.adaptiveStyle(
                            _editingMessage != null
                                ? _editingMessage!.body
                                : _replyingTo!.previewText,
                            fontSize: 12,
                            color: BbblColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cancel (Esc)',
                    onPressed: _cancelComposerMode,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    padding: EdgeInsets.zero,
                    icon: const BbblIcon('close', size: 14, color: BbblColors.textSecondary),
                  ),
                ],
              ),
            ),

          // Staged Photo Preview
          if (_stagedImageBytes != null)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: BbblColors.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BbblColors.border),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Image.memory(
                      _stagedImageBytes!,
                      width: 52,
                      height: 52,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Photo ready to send',
                      style: TextStyle(fontSize: 12.5, color: BbblColors.textPrimary),
                    ),
                  ),
                  IconButton(
                    onPressed: () => setState(() {
                      _stagedImageBytes = null;
                      _stagedImageName = 'photo.jpg';
                    }),
                    icon: const BbblIcon('close', size: 15, color: BbblColors.textSecondary),
                  ),
                ],
              ),
            ),

          // Bottom Composer or Live Voice Recorder
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: _isRecordingVoice ? _buildVoiceRecorderBar() : _buildComposerBar(c),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildDateSeparator(DateTime localDt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(localDt.year, localDt.month, localDt.day);
    final diff = today.difference(target).inDays;
    final label = diff == 0
        ? 'Today'
        : (diff == 1
            ? 'Yesterday'
            : '${localDt.year}-${localDt.month.toString().padLeft(2, '0')}-${localDt.day.toString().padLeft(2, '0')}');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          const Expanded(child: Divider(color: BbblColors.borderSubtle)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label,
              style: BbblTheme.monoStyle(fontSize: 10.5, color: BbblColors.textMuted),
            ),
          ),
          const Expanded(child: Divider(color: BbblColors.borderSubtle)),
        ],
      ),
    );
  }

  Widget _buildVoiceRecorderBar() {
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: BbblColors.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: BbblColors.danger),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: BbblColors.danger,
            ),
          ),
          const SizedBox(width: 8),
          ValueListenableBuilder<int>(
            valueListenable: _recordSecondsNotifier,
            builder: (_, sec, __) => Text(
              _formatDuration(sec),
              style: BbblTheme.monoStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: BbblColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: SizedBox(
              height: 24,
              child: ValueListenableBuilder<List<double>>(
                valueListenable: _liveBarsNotifier,
                builder: (_, bars, __) => Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: bars.map((lvl) {
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.3),
                        child: Container(
                          height: (lvl * 22).clamp(3.0, 22.0),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Tooltip(
            message: 'Cancel Recording',
            child: InkWell(
              onTap: _cancelVoiceRecord,
              borderRadius: BorderRadius.circular(8),
              splashFactory: NoSplash.splashFactory,
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: BbblColors.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: BbblColors.border),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BbblIcon('trash', size: 13.5, color: BbblColors.danger),
                    SizedBox(width: 5),
                    Text(
                      'Cancel',
                      style: TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontFamilyFallback: BbblTheme.fontFallback,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          BbblAnimatedButton(
            onTap: _finishAndSendVoiceRecord,
            label: 'Send',
            iconName: 'send',
            isPrimary: true,
            compact: true,
          ),
        ],
      ),
    );
  }

  Widget _buildComposerBar(AppController c) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _inputCtrl,
      builder: (context, textVal, _) {
        final canSend = textVal.text.trim().isNotEmpty || _stagedImageBytes != null;
        final dir = TextDirectionHelper.detectDirection(textVal.text);

        return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: BbblColors.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: BbblColors.border),
      ),
      child: Row(
        children: [
          if (_editingMessage == null) ...[
            BbblIconAction(
              iconName: 'photo',
              tooltip: 'Attach Photo',
              onTap: _pickPhoto,
              size: 36,
            ),
            const SizedBox(width: 4),
            BbblIconAction(
              iconName: 'paperclip',
              tooltip: 'Attach Files (up to 10 MB)',
              onTap: _pickFile,
              size: 36,
            ),
            const SizedBox(width: 4),
            Tooltip(
              message: 'Apple Emojis',
              child: InkWell(
                onTap: _openComposerEmojiPicker,
                borderRadius: BorderRadius.circular(8),
                splashFactory: NoSplash.splashFactory,
                child: Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: BbblColors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: BbblColors.border),
                  ),
                  child: const AppleEmoji('😀', size: 19),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): _cancelComposerMode,
              },
              child: Actions(
                actions: <Type, Action<Intent>>{
                  PasteTextIntent: CallbackAction<PasteTextIntent>(
                    onInvoke: (_) {
                      _handlePaste(fallbackToTextField: true);
                      return null;
                    },
                  ),
                },
                child: Directionality(
                  textDirection: dir,
                  child: Builder(
                    builder: (context) {
                      final inputStyle = TextDirectionHelper.adaptiveStyle(
                        _inputCtrl.text,
                        fontSize: 13.5,
                        color: BbblColors.textPrimary,
                      );
                      const inputPad = EdgeInsets.symmetric(horizontal: 8, vertical: 8);
                      return AppleEmojiComposerOverlay(
                        controller: _inputCtrl,
                        scrollController: _inputScrollCtrl,
                        style: inputStyle,
                        textDirection: dir,
                        contentPadding: inputPad,
                        child: TextField(
                          controller: _inputCtrl,
                          scrollController: _inputScrollCtrl,
                          focusNode: _inputFocus,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onChanged: _onInputChanged,
                          onSubmitted: (_) => _sendMessage(),
                          style: inputStyle,
                          decoration: InputDecoration(
                            hintText: _editingMessage != null
                                ? 'Edit your message...'
                                : 'Message ${c.friendPresence?.displayName ?? c.settings.roomCode}...',
                            hintStyle: const TextStyle(
                              fontFamily: BbblTheme.fontSans,
                              fontFamilyFallback: BbblTheme.fontFallback,
                              color: BbblColors.textMuted,
                              fontSize: 13,
                            ),
                            isDense: true,
                            isCollapsed: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: inputPad,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          if (_editingMessage == null && !canSend)
            BbblIconAction(
              iconName: 'mic',
              tooltip: 'Record Voice Message',
              onTap: _startVoiceRecord,
              iconColor: BbblColors.textPrimary,
              size: 36,
            )
          else
            BbblAnimatedButton(
              onTap: canSend ? _sendMessage : null,
              label: _editingMessage != null ? 'Save' : 'Send',
              iconName: _editingMessage != null ? 'check' : 'send',
              isPrimary: true,
              compact: true,
            ),
        ],
      ),
    );
      },
    );
  }

  Widget _buildOnboardingEmptyState() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: BbblColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: BbblColors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset('assets/branding/bbbl_logo.png', width: 52, height: 52),
            ),
            const SizedBox(height: 14),
            const Text(
              'Connect Your Private Relay',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: BbblColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Set up your free private relay in 1 click inside Settings, or configure a proxy if direct connection is restricted.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: BbblColors.textSecondary, height: 1.5),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                BbblAnimatedButton(
                  onTap: widget.onOpenSettings,
                  label: 'Open Settings',
                  iconName: 'settings',
                  isPrimary: true,
                  compact: true,
                ),
                const SizedBox(width: 10),
                BbblAnimatedButton(
                  onTap: widget.onOpenProxy,
                  label: 'Proxy Settings',
                  iconName: 'shield',
                  isPrimary: false,
                  compact: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _connectionPill(WsConnectionState state) {
    final (label, col) = switch (state) {
      WsConnectionState.connected => ('Connected', BbblColors.online),
      WsConnectionState.connecting => ('Connecting...', BbblColors.warning),
      WsConnectionState.roomFull => ('Room Full', BbblColors.danger),
      WsConnectionState.error => ('Reconnecting', BbblColors.danger),
      WsConnectionState.disconnected => ('Offline', BbblColors.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: BbblColors.surfaceElevated,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: BbblColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: col),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: BbblColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _DiscordMessageRow extends StatefulWidget {
  const _DiscordMessageRow({
    super.key,
    required this.msg,
    required this.isMe,
    required this.myUserId,
    required this.grouped,
    required this.avatarData,
    required this.playbackNotifier,
    required this.downloadsNotifier,
    required this.onToggleVoice,
    required this.onSeekVoice,
    required this.onCycleSpeed,
    required this.onDownloadMedia,
    required this.onOpenMedia,
    required this.onShowInFolder,
    required this.onFetchMedia,
    required this.onOpenPhoto,
    required this.onReply,
    required this.onEdit,
    required this.onCopy,
    required this.onPin,
    required this.onDelete,
    required this.onReact,
    required this.onPickReaction,
    required this.onContextMenu,
  });

  final ChatMessage msg;
  final bool isMe;
  final String myUserId;
  final bool grouped;
  final String? avatarData;
  final ValueNotifier<VoicePlaybackState> playbackNotifier;
  final ValueNotifier<Map<String, MediaDownloadState>> downloadsNotifier;
  final VoidCallback onToggleVoice;
  final ValueChanged<double> onSeekVoice;
  final VoidCallback onCycleSpeed;
  final VoidCallback onDownloadMedia;
  final VoidCallback onOpenMedia;
  final VoidCallback onShowInFolder;
  final VoidCallback onFetchMedia;
  final VoidCallback onOpenPhoto;
  final VoidCallback onReply;
  final VoidCallback onEdit;
  final VoidCallback onCopy;
  final VoidCallback onPin;
  final VoidCallback onDelete;
  final ValueChanged<String> onReact;
  final VoidCallback onPickReaction;
  final ValueChanged<Offset> onContextMenu;

  @override
  State<_DiscordMessageRow> createState() => _DiscordMessageRowState();
}

class _DiscordMessageRowState extends State<_DiscordMessageRow> {
  bool _hovered = false;

  String _formatDur(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final msg = widget.msg;
    final textDir = TextDirectionHelper.detectDirection(msg.body);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: widget.onReply,
        onSecondaryTapDown: (d) => widget.onContextMenu(d.globalPosition),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              margin: EdgeInsets.only(top: widget.grouped ? 1 : 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _hovered ? BbblColors.surface : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!widget.grouped)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: BbblAvatar(
                        displayName: msg.senderName,
                        avatarData: widget.avatarData,
                        size: 36,
                      ),
                    )
                  else
                    SizedBox(
                      width: 36,
                      child: _hovered
                          ? Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                BbblFormatters.formatMessageTime(msg.timestamp),
                                style: BbblTheme.monoStyle(
                                  fontSize: 9.5,
                                  color: BbblColors.textMuted,
                                ),
                              ),
                            )
                          : null,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Reply Quote Preview
                        if (msg.hasReply)
                          Container(
                            margin: const EdgeInsets.only(bottom: 5),
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            decoration: const BoxDecoration(
                              color: BbblColors.surfaceElevated,
                              borderRadius: BorderRadius.all(Radius.circular(6)),
                              border: Border(
                                left: BorderSide(color: Colors.white, width: 2.5),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  msg.replyToSender ?? 'Reply',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    msg.replyToBody ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: BbblColors.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                        if (!widget.grouped)
                          Row(
                            children: [
                              Text(
                                msg.senderName,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: widget.isMe ? Colors.white : BbblColors.primaryBright,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                BbblFormatters.formatMessageTime(msg.timestamp),
                                style: BbblTheme.monoStyle(
                                  fontSize: 10.5,
                                  color: BbblColors.textMuted,
                                ),
                              ),
                              if (msg.isEdited) ...[
                                const SizedBox(width: 6),
                                const Text(
                                  '(edited)',
                                  style: TextStyle(fontSize: 10.5, color: BbblColors.textMuted),
                                ),
                              ],
                              if (msg.pinned) ...[
                                const SizedBox(width: 6),
                                const Icon(Icons.push_pin, size: 11.5, color: BbblColors.textSecondary),
                              ],
                              if (widget.isMe) ...[
                                const SizedBox(width: 6),
                                BbblIcon(
                                  msg.isReadByOther(widget.myUserId) ? 'check_double' : 'check',
                                  size: 12,
                                  color: msg.isReadByOther(widget.myUserId)
                                      ? Colors.white
                                      : BbblColors.textMuted,
                                ),
                              ],
                            ],
                          ),

                        if (msg.hasText)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Directionality(
                              textDirection: textDir,
                              child: AppleEmojiText(
                                msg.body,
                                textDirection: textDir,
                                allowJumbo: true,
                                style: TextDirectionHelper.adaptiveStyle(
                                  msg.body,
                                  fontSize: 13.5,
                                  color: BbblColors.textPrimary,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ),

                        // Playable Monochrome Voice Note Bubble
                        if (msg.hasAudio)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: ValueListenableBuilder<VoicePlaybackState>(
                              valueListenable: widget.playbackNotifier,
                              builder: (_, pb, __) => _buildVoiceBubble(msg, pb),
                            ),
                          ),

                        // Photo Attachment
                        if (msg.hasImage)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _buildImageThumb(msg),
                          ),

                        // File Attachment
                        if (msg.hasFile)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _buildFileCard(msg),
                          ),

                        // Emoji Reaction Pills
                        if (msg.reactions.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: msg.reactions.entries.map((entry) {
                                final reactedByMe = entry.value.contains(widget.myUserId);
                                return InkWell(
                                  onTap: () => widget.onReact(entry.key),
                                  borderRadius: BorderRadius.circular(12),
                                  splashFactory: NoSplash.splashFactory,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: reactedByMe
                                          ? Colors.white.withValues(alpha: 0.14)
                                          : BbblColors.surfaceElevated,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: reactedByMe ? Colors.white : BbblColors.border,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AppleEmoji(entry.key, size: 15),
                                        const SizedBox(width: 5),
                                        Text(
                                          '${entry.value.length}',
                                          style: BbblTheme.monoStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: BbblColors.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Hover Quick-Action Pill (Discord/Telegram style)
            if (_hovered)
              Positioned(
                top: 2,
                right: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  decoration: BoxDecoration(
                    color: BbblColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: BbblColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final emoji in const ['👍', '❤️', '😂', '🔥', '😮'])
                        _hoverEmojiBtn(emoji, () => widget.onReact(emoji)),
                      _hoverIconBtn(Icons.add_reaction_outlined, 'More Reactions', widget.onPickReaction),
                      Container(
                        width: 1,
                        height: 16,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        color: BbblColors.border,
                      ),
                      _hoverIconBtn(Icons.reply, 'Reply', widget.onReply),
                      if (widget.isMe && msg.hasText && !msg.hasAudio && !msg.hasFile)
                        _hoverIconBtn(Icons.edit_outlined, 'Edit', widget.onEdit),
                      if (msg.hasText)
                        _hoverIconBtn(Icons.copy_outlined, 'Copy', widget.onCopy),
                      _hoverIconBtn(
                        msg.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                        msg.pinned ? 'Unpin' : 'Pin',
                        widget.onPin,
                      ),
                      if (msg.hasImage || msg.hasAudio || msg.hasFile)
                        _hoverIconBtn(
                          Icons.download_rounded,
                          'Download',
                          widget.onDownloadMedia,
                        ),
                      _hoverIconBtn(
                        Icons.delete_outline,
                        'Delete',
                        widget.onDelete,
                        color: BbblColors.danger,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _hoverEmojiBtn(String emoji, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      splashFactory: NoSplash.splashFactory,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: AppleEmoji(emoji, size: 16),
      ),
    );
  }

  Widget _hoverIconBtn(
    IconData icon,
    String tooltip,
    VoidCallback onTap, {
    Color color = BbblColors.textSecondary,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(5),
        splashFactory: NoSplash.splashFactory,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 15, color: color),
        ),
      ),
    );
  }

  Widget _buildVoiceBubble(ChatMessage msg, VoicePlaybackState pb) {
    final isThisTrack = pb.playingMessageId == msg.id;
    final isPlaying = isThisTrack && pb.isPlaying;
    final bars = msg.audioWaveform;
    final progress = isThisTrack ? pb.progress : 0.0;
    final playedBars = (progress * bars.length).floor();
    final elapsedSec = isThisTrack ? pb.elapsedSeconds : 0;
    final speedLabel = pb.speed == 1.0
        ? '1x'
        : (pb.speed == 1.5 ? '1.5x' : '2x');

    return ValueListenableBuilder<Map<String, MediaDownloadState>>(
      valueListenable: widget.downloadsNotifier,
      builder: (_, dlMap, __) {
        final dl = dlMap[msg.id];
        final isDownloading = dl?.status == MediaTransferStatus.downloading;

        return Container(
          constraints: const BoxConstraints(maxWidth: 356),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: BbblColors.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isPlaying ? Colors.white : BbblColors.border,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: widget.onToggleVoice,
                    borderRadius: BorderRadius.circular(18),
                    splashFactory: NoSplash.splashFactory,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                      ),
                      alignment: Alignment.center,
                      child: isDownloading
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: BbblColors.bg,
                              ),
                            )
                          : BbblIcon(
                              isPlaying ? 'pause' : 'play',
                              size: 14,
                              color: BbblColors.bg,
                            ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (ctx, box) {
                        void handleSeek(Offset localPos) {
                          if (box.maxWidth <= 0) return;
                          final frac = (localPos.dx / box.maxWidth).clamp(0.0, 0.98);
                          widget.onSeekVoice(frac);
                        }

                        return MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) => handleSeek(d.localPosition),
                            onHorizontalDragUpdate: (d) => handleSeek(d.localPosition),
                            child: SizedBox(
                              height: 26,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: List<Widget>.generate(bars.length, (i) {
                                  final active = isThisTrack && i <= playedBars;
                                  return Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 1.1),
                                      child: Container(
                                        height: (bars[i] * 22).clamp(3.0, 22.0),
                                        decoration: BoxDecoration(
                                          color: active ? Colors.white : BbblColors.textMuted,
                                          borderRadius: BorderRadius.circular(2),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    isThisTrack
                        ? '${_formatDur(elapsedSec)} / ${_formatDur(msg.audioDurationSeconds)}'
                        : _formatDur(msg.audioDurationSeconds),
                    style: BbblTheme.monoStyle(
                      fontSize: 10.5,
                      color: BbblColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 7),
                  InkWell(
                    onTap: widget.onCycleSpeed,
                    borderRadius: BorderRadius.circular(6),
                    splashFactory: NoSplash.splashFactory,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: BbblColors.surface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: pb.speed > 1.0 ? Colors.white : BbblColors.border,
                        ),
                      ),
                      child: Text(
                        speedLabel,
                        style: BbblTheme.monoStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (isDownloading && dl != null) ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: dl.progress > 0 ? dl.progress : null,
                  minHeight: 2,
                  backgroundColor: BbblColors.surface,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildImageThumb(ChatMessage msg) {
    if (!msg.isMediaRef) {
      final bytes = ImageCompressor.decodeDataUri(msg.imageData);
      if (bytes == null) return const SizedBox.shrink();
      return _imageMemoryBox(bytes);
    }

    return ValueListenableBuilder<Map<String, MediaDownloadState>>(
      valueListenable: widget.downloadsNotifier,
      builder: (_, dlMap, __) {
        final dl = dlMap[msg.id];
        if (dl?.bytes != null && dl!.bytes!.isNotEmpty) {
          return _imageMemoryBox(dl.bytes!);
        }
        final isLoading = dl?.status == MediaTransferStatus.downloading;
        return InkWell(
          onTap: widget.onFetchMedia,
          borderRadius: BorderRadius.circular(9),
          splashFactory: NoSplash.splashFactory,
          child: Container(
            width: 240,
            height: 130,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: BbblColors.surfaceElevated,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: BbblColors.border),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const BbblIcon('photo', size: 22, color: BbblColors.textSecondary),
                const SizedBox(height: 8),
                Text(
                  isLoading
                      ? 'Downloading ${dl!.percent}%'
                      : 'Click to load photo',
                  style: BbblTheme.monoStyle(
                    fontSize: 11,
                    color: BbblColors.textSecondary,
                  ),
                ),
                if (isLoading && dl != null) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: dl.progress > 0 ? dl.progress : null,
                    minHeight: 2.5,
                    backgroundColor: BbblColors.surface,
                    valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _imageMemoryBox(Uint8List bytes) {
    return InkWell(
      onTap: widget.onOpenPhoto,
      borderRadius: BorderRadius.circular(9),
      splashFactory: NoSplash.splashFactory,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320, maxHeight: 240),
          child: Image.memory(
            bytes,
            cacheWidth: 640,
            filterQuality: FilterQuality.low,
            fit: BoxFit.cover,
            gaplessPlayback: true,
          ),
        ),
      ),
    );
  }

  Widget _buildFileCard(ChatMessage msg) {
    final ext = msg.fileExtension;
    final name = msg.fileName.isNotEmpty ? msg.fileName : 'Attachment';
    final sizeLabel = msg.fileSizeBytes > 0
        ? BbblFormatters.formatBytes(msg.fileSizeBytes)
        : 'File';
    final nameDir = TextDirectionHelper.detectDirection(name);
    final caption = msg.fileCaption;

    return ValueListenableBuilder<Map<String, MediaDownloadState>>(
      valueListenable: widget.downloadsNotifier,
      builder: (_, dlMap, __) {
        final dl = dlMap[msg.id];
        final isDownloading = dl?.status == MediaTransferStatus.downloading;
        final isCached = dl?.status == MediaTransferStatus.completed &&
            dl?.localPath != null;

        final subText = isDownloading && dl != null
            ? 'Downloading ${dl.percent}% · ${BbblFormatters.formatBytes(dl.transferredBytes)} / ${BbblFormatters.formatBytes(dl.totalBytes)}'
            : (isCached ? '$sizeLabel · Ready' : sizeLabel);

        return Container(
          constraints: const BoxConstraints(maxWidth: 370),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          decoration: BoxDecoration(
            color: BbblColors.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: BbblColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: BbblColors.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BbblColors.border),
                    ),
                    alignment: Alignment.center,
                    child: ext.isNotEmpty && ext.length <= 4
                        ? Text(
                            ext,
                            style: BbblTheme.monoStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          )
                        : const BbblIcon('file', size: 17, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Directionality(
                          textDirection: nameDir,
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextDirectionHelper.adaptiveStyle(
                              name,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: BbblColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BbblTheme.monoStyle(
                            fontSize: 10.5,
                            color: BbblColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _fileMiniAction(
                    tooltip: 'Open',
                    iconName: 'file',
                    onTap: widget.onOpenMedia,
                  ),
                  const SizedBox(width: 4),
                  _fileMiniAction(
                    tooltip: 'Save As',
                    iconName: 'download',
                    onTap: widget.onDownloadMedia,
                  ),
                  const SizedBox(width: 4),
                  _fileMiniAction(
                    tooltip: 'Show in Folder',
                    iconName: 'folder',
                    onTap: widget.onShowInFolder,
                  ),
                ],
              ),
              if (isDownloading && dl != null) ...[
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: dl.progress > 0 ? dl.progress : null,
                    minHeight: 2.5,
                    backgroundColor: BbblColors.surface,
                    valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
              ],
              if (caption.isNotEmpty) ...[
                const SizedBox(height: 6),
                AppleEmojiText(
                  caption,
                  textDirection: TextDirectionHelper.detectDirection(caption),
                  style: TextDirectionHelper.adaptiveStyle(
                    caption,
                    fontSize: 12.5,
                    color: BbblColors.textPrimary,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _fileMiniAction({
    required String tooltip,
    required String iconName,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        splashFactory: NoSplash.splashFactory,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: BbblColors.surface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: BbblColors.border),
          ),
          alignment: Alignment.center,
          child: BbblIcon(iconName, size: 13.5, color: Colors.white),
        ),
      ),
    );
  }
}

/// Optimistic outgoing upload bubble showing live transfer progress, size, Cancel, and Retry.
class _PendingUploadCard extends StatelessWidget {
  const _PendingUploadCard({
    required this.upload,
    required this.onCancel,
    required this.onRetry,
  });

  final PendingMediaUpload upload;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final isFailed = upload.status == MediaTransferStatus.failed;
    final label = switch (upload.kind) {
      MediaTransferKind.voice =>
        'Voice message (${ChatMessage.formatDurationClock(upload.durationSeconds)})',
      MediaTransferKind.image => upload.fileName,
      MediaTransferKind.file => upload.fileName,
    };
    final statusLine = isFailed
        ? (upload.errorMessage ?? 'Upload failed')
        : 'Uploading ${upload.percent}% · ${BbblFormatters.formatBytes(upload.transferredBytes)} / ${BbblFormatters.formatBytes(upload.totalBytes)}';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: BbblColors.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isFailed ? BbblColors.danger : BbblColors.border,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (upload.previewBytes != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.memory(
                    upload.previewBytes!,
                    width: 34,
                    height: 34,
                    cacheWidth: 68,
                    fit: BoxFit.cover,
                  ),
                )
              else
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: BbblColors.surface,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: BbblColors.border),
                  ),
                  alignment: Alignment.center,
                  child: BbblIcon(
                    upload.kind == MediaTransferKind.voice ? 'mic' : 'file',
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: BbblTheme.fontSans,
                        fontFamilyFallback: BbblTheme.fontFallback,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: BbblColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BbblTheme.monoStyle(
                        fontSize: 10.5,
                        color: isFailed
                            ? BbblColors.danger
                            : BbblColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isFailed)
                TextButton(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: Size.zero,
                  ),
                  child: const Text(
                    'Retry',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
              IconButton(
                tooltip: isFailed ? 'Dismiss' : 'Cancel Upload',
                onPressed: onCancel,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                icon: const BbblIcon('close', size: 13.5, color: BbblColors.textSecondary),
              ),
            ],
          ),
          if (!isFailed) ...[
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: upload.progress > 0 ? upload.progress : null,
                minHeight: 2.5,
                backgroundColor: BbblColors.surface,
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
