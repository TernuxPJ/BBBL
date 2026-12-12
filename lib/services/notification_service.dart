import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:local_notifier/local_notifier.dart';

typedef _PlaySoundWNative = Int32 Function(
  Pointer<Void> pszSound,
  IntPtr hmod,
  Uint32 fdwSound,
);
typedef _PlaySoundWDart = int Function(
  Pointer<Void> pszSound,
  int hmod,
  int fdwSound,
);

/// Native Windows desktop toast notifications and studio-synthesized harmonic glass chimes.
/// Plays bundled `assets/sounds/notify_message.wav` and `notify_nudge.wav` directly from
/// native memory via Win32 `winmm.dll` `PlaySoundW` (`SND_MEMORY | SND_ASYNC | SND_NODEFAULT`).
class NotificationService {
  static const int _sndAsync = 0x0001;
  static const int _sndNoDefault = 0x0002;
  static const int _sndMemory = 0x0004;

  bool _initialized = false;
  Pointer<Uint8>? _msgSoundPtr;
  Pointer<Uint8>? _nudgeSoundPtr;

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      await localNotifier.setup(
        appName: 'BBBL',
        shortcutPolicy: ShortcutPolicy.requireCreate,
      );
    } catch (_) {}

    if (Platform.isWindows) {
      await _preloadSounds();
    }
    _initialized = true;
  }

  Future<void> _preloadSounds() async {
    try {
      final msgData = await rootBundle.load('assets/sounds/notify_message.wav');
      _msgSoundPtr = _copyToNative(msgData.buffer.asUint8List());
    } catch (_) {}
    try {
      final nudgeData = await rootBundle.load('assets/sounds/notify_nudge.wav');
      _nudgeSoundPtr = _copyToNative(nudgeData.buffer.asUint8List());
    } catch (_) {}
  }

  Pointer<Uint8> _copyToNative(Uint8List bytes) {
    final ptr = calloc<Uint8>(bytes.length);
    ptr.asTypedList(bytes.length).setAll(0, bytes);
    return ptr;
  }

  Future<void> showSystemToast({
    required String title,
    required String body,
    bool playSound = true,
    bool urgent = false,
  }) async {
    if (playSound) playChime(urgent: urgent);
    try {
      if (!_initialized) await initialize();
      final notification = LocalNotification(
        title: title,
        body: body,
        silent: true, // Use BBBL's custom harmonic chime instead of harsh OS beep
      );
      await notification.show();
    } catch (_) {}
  }

  /// Plays BBBL's custom crystalline chime asynchronously with zero lag.
  void playChime({bool urgent = false}) {
    if (!Platform.isWindows) return;
    try {
      final ptr = urgent ? (_nudgeSoundPtr ?? _msgSoundPtr) : _msgSoundPtr;
      if (ptr == null) return;
      final winmm = DynamicLibrary.open('winmm.dll');
      final playSoundW = winmm.lookupFunction<_PlaySoundWNative, _PlaySoundWDart>('PlaySoundW');
      playSoundW(ptr.cast<Void>(), 0, _sndMemory | _sndAsync | _sndNoDefault);
    } catch (_) {}
  }

  void dispose() {
    if (_msgSoundPtr != null) {
      calloc.free(_msgSoundPtr!);
      _msgSoundPtr = null;
    }
    if (_nudgeSoundPtr != null) {
      calloc.free(_nudgeSoundPtr!);
      _nudgeSoundPtr = null;
    }
  }
}
