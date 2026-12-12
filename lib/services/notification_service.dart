import 'dart:ffi';
import 'dart:io';
import 'package:local_notifier/local_notifier.dart';

typedef _MessageBeepNative = Int32 Function(Uint32 uType);
typedef _MessageBeepDart = int Function(int uType);

/// Native Windows desktop toast notifications and subtle system chime alerts for BBBL.
class NotificationService {
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      await localNotifier.setup(
        appName: 'BBBL',
        shortcutPolicy: ShortcutPolicy.requireCreate,
      );
      _initialized = true;
    } catch (_) {}
  }

  Future<void> show({
    required String title,
    required String body,
    bool playSound = true,
  }) async {
    if (playSound) playChime();
    try {
      if (!_initialized) await initialize();
      final notification = LocalNotification(
        title: title,
        body: body,
      );
      await notification.show();
    } catch (_) {}
  }

  void playChime({bool urgent = false}) {
    if (!Platform.isWindows) return;
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final beep = user32.lookupFunction<_MessageBeepNative, _MessageBeepDart>('MessageBeep');
      // 0x00000040 = MB_ICONASTERISK, 0x00000030 = MB_ICONEXCLAMATION
      beep(urgent ? 0x00000030 : 0x00000040);
    } catch (_) {}
  }
}
