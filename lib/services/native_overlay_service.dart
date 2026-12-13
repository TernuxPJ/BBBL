import 'dart:io';
import 'package:flutter/services.dart';

/// Dart MethodChannel bridge to BBBL's independent native Win32 windows:
/// - Telegram Desktop-style bottom-right floating notification (works even when hidden in tray)
/// - OryvexVPN-style taskbar system tray popover (never touches or closes main BBBL window)
class NativeOverlayService {
  NativeOverlayService._();

  static const MethodChannel _channel = MethodChannel('bbbl/native_desktop_ui');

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
      }
    });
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
