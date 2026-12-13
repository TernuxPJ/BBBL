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
/// Plays bundled `assets/sounds/notify_message.wav` and `notify_nudge.wav` directly
/// from native memory via Win32 `winmm.dll` `PlaySoundW` with safe shutdown cleanup.
class NotificationService {
  static const int _sndAsync = 0x0001;
  static const int _sndNoDefault = 0x0002;
  static const int _sndMemory = 0x0004;

  bool _initialized = false;
  bool _disposed = false;
  Pointer<Uint8>? _msgSoundPtr;
  Pointer<Uint8>? _nudgeSoundPtr;
  _PlaySoundWDart? _playSoundW;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    if (Platform.isWindows) {
      try {
        final winmm = DynamicLibrary.open('winmm.dll');
        _playSoundW = winmm.lookupFunction<_PlaySoundWNative, _PlaySoundWDart>('PlaySoundW');
      } catch (_) {}
      await _preloadSounds();
    }
    _initialized = true;
  }

  Future<void> _preloadSounds() async {
    try {
      final msgData = await rootBundle.load('assets/sounds/notify_message.wav');
      if (!_disposed) {
        _msgSoundPtr = _copyToNative(msgData.buffer.asUint8List());
      }
    } catch (_) {}
    try {
      final nudgeData = await rootBundle.load('assets/sounds/notify_nudge.wav');
      if (!_disposed) {
        _nudgeSoundPtr = _copyToNative(nudgeData.buffer.asUint8List());
      }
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
    if (_disposed) return;
    if (!_initialized) await initialize();
    if (playSound) playChime(urgent: urgent);
  }

  void playChime({bool urgent = false}) {
    if (!Platform.isWindows || _disposed) return;
    try {
      final playFn = _playSoundW;
      final ptr = urgent ? (_nudgeSoundPtr ?? _msgSoundPtr) : _msgSoundPtr;
      if (playFn == null || ptr == null) return;
      playFn(ptr.cast<Void>(), 0, _sndMemory | _sndAsync | _sndNoDefault);
    } catch (_) {}
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // Stop any async audio playback BEFORE freeing native memory buffers
    try {
      _playSoundW?.call(nullptr, 0, 0);
    } catch (_) {}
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
