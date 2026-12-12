import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show rootBundle;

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

/// BBBL custom notification audio engine.
/// Never invokes the default Windows Action Center toast; visual notifications
/// are rendered exclusively by BBBL's Telegram Desktop-style floating toast card.
/// Plays bundled `assets/sounds/notify_message.wav` and `notify_nudge.wav` directly
/// from native memory via Win32 `winmm.dll` `PlaySoundW`.
class NotificationService {
  static const int _sndAsync = 0x0001;
  static const int _sndNoDefault = 0x0002;
  static const int _sndMemory = 0x0004;

  bool _initialized = false;
  Pointer<Uint8>? _msgSoundPtr;
  Pointer<Uint8>? _nudgeSoundPtr;

  Future<void> initialize() async {
    if (_initialized) return;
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

  /// Plays BBBL's custom crystalline chime without triggering Windows' default grey toast.
  Future<void> showSystemToast({
    required String title,
    required String body,
    bool playSound = true,
    bool urgent = false,
  }) async {
    if (!_initialized) await initialize();
    if (playSound) playChime(urgent: urgent);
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
