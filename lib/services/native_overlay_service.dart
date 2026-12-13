import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

class NativeClipboardPayload {
  const NativeClipboardPayload({
    required this.type,
    this.imageBytes,
    this.filePaths = const <String>[],
  });

  /// `'image'`, `'files'`, or `'text'`.
  final String type;
  final Uint8List? imageBytes;
  final List<String> filePaths;
}

/// Dart MethodChannel bridge to BBBL's independent native Win32 windows:
/// - Telegram Desktop-style bottom-right floating notification (works even when hidden in tray)
/// - OryvexVPN-style taskbar system tray popover (never touches or closes main BBBL window)
/// - Native Win32 Drag-and-Drop (`WM_DROPFILES`) & Clipboard Image/File Paste (`Ctrl+V`)
class NativeOverlayService {
  NativeOverlayService._();

  static const MethodChannel _channel = MethodChannel('bbbl/native_desktop_ui');
  static final StreamController<List<String>> _droppedFilesController =
      StreamController<List<String>>.broadcast();

  /// Broadcast stream of file/image paths dropped onto the BBBL window.
  static Stream<List<String>> get droppedFilesStream =>
      _droppedFilesController.stream;

  static void setActionHandler({
    required void Function(String action) onTrayAction,
    required VoidCallback onToastClicked,
  }) {
    if (!Platform.isWindows) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTrayAction') {
        final args = call.arguments;
        if (args is Map && args['action'] is String) {
          onTrayAction(args['action'] as String);
        }
      } else if (call.method == 'onToastClicked') {
        onToastClicked();
      } else if (call.method == 'onFilesDropped') {
        final args = call.arguments;
        if (args is Map && args['paths'] is List) {
          final paths = (args['paths'] as List)
              .whereType<String>()
              .where((p) => p.trim().isNotEmpty)
              .toList();
          if (paths.isNotEmpty) {
            _droppedFilesController.add(paths);
          }
        }
      }
    });
  }

  /// Reads the Windows clipboard for copied files (`CF_HDROP`), screenshots/images
  /// (`PNG` / `CF_BITMAP`), or falls back to `'text'`.
  static Future<NativeClipboardPayload> readClipboard() async {
    if (!Platform.isWindows) {
      return const NativeClipboardPayload(type: 'text');
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>('getClipboardPayload');
      if (raw is Map) {
        final type = (raw['type'] ?? 'text').toString();
        if (type == 'image' && raw['bytes'] is Uint8List) {
          return NativeClipboardPayload(
            type: 'image',
            imageBytes: raw['bytes'] as Uint8List,
          );
        }
        if (type == 'files' && raw['paths'] is List) {
          final paths = (raw['paths'] as List)
              .whereType<String>()
              .where((p) => p.trim().isNotEmpty)
              .toList();
          if (paths.isNotEmpty) {
            return NativeClipboardPayload(type: 'files', filePaths: paths);
          }
        }
      }
    } catch (_) {}
    return const NativeClipboardPayload(type: 'text');
  }

  static Future<void> showDesktopToast({
    required String title,
    required String body,
    required String timeText,
    bool isError = false,
    String? avatarData,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('showToast', <String, dynamic>{
        'title': title,
        'body': body,
        'timeText': timeText,
        'isError': isError,
        'avatarData': avatarData ?? '',
      });
    } catch (_) {}
  }

  static Future<void> hideDesktopToast() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('hideToast');
    } catch (_) {}
  }

  static Future<void> toggleTrayPopover({
    required bool connected,
    required String subtitle,
    required String statusLabel,
    required String roomCode,
    required bool autoGameDetect,
    required bool notificationsEnabled,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('toggleTrayPopover', <String, dynamic>{
        'connected': connected,
        'subtitle': subtitle,
        'statusLabel': statusLabel,
        'roomCode': roomCode,
        'autoGameDetect': autoGameDetect,
        'notificationsEnabled': notificationsEnabled,
      });
    } catch (_) {}
  }

  static Future<void> updateTrayPopover({
    required bool connected,
    required String subtitle,
    required String statusLabel,
    required String roomCode,
    required bool autoGameDetect,
    required bool notificationsEnabled,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('updateTrayPopover', <String, dynamic>{
        'connected': connected,
        'subtitle': subtitle,
        'statusLabel': statusLabel,
        'roomCode': roomCode,
        'autoGameDetect': autoGameDetect,
        'notificationsEnabled': notificationsEnabled,
      });
    } catch (_) {}
  }

  static Future<void> hideTrayPopover() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('hideTrayPopover');
    } catch (_) {}
  }
}
