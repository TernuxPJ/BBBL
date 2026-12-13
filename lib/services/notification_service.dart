import 'dart:async';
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

typedef _MessageBeepNative = Int32 Function(Uint32 uType);
typedef _MessageBeepDart = int Function(int uType);

/// BBBL custom notification audio engine.
/// Plays bundled `assets/sounds/notify_message.wav` and `notify_nudge.wav` via
/// Win32 `winmm.dll` `PlaySoundW` (in-memory first, with `%TEMP%\BBBL\sounds`
/// `SND_FILENAME` and `user32.dll` `MessageBeep` fallbacks so sound never fails silently).
class NotificationService {
  static const int _sndAsync = 0x0001;
  static const int _sndNoDefault = 0x0002;
  static const int _sndMemory = 0x0004;
  static const int _sndFilename = 0x00020000;

  static const int _mbIconExclamation = 0x00000030;
  static const int _mbIconAsterisk = 0x00000040;

  bool _initialized = false;
  bool _initializing = false;
  bool _disposed = false;

  Pointer<Uint8>? _msgSoundPtr;
  Pointer<Uint8>? _nudgeSoundPtr;
  String? _msgSoundPath;
  String? _nudgeSoundPath;

  _PlaySoundWDart? _playSoundW;
  _MessageBeepDart? _messageBeep;

  Future<void> initialize() async {
    if (_initialized || _initializing || _disposed) return;
    _initializing = true;
    try {
      if (Platform.isWindows) {
        try {
          final winmm = DynamicLibrary.open('winmm.dll');
          _playSoundW = winmm
              .lookupFunction<_PlaySoundWNative, _PlaySoundWDart>('PlaySoundW');
        } catch (_) {}
        try {
          final user32 = DynamicLibrary.open('user32.dll');
          _messageBeep = user32
              .lookupFunction<_MessageBeepNative, _MessageBeepDart>('MessageBeep');
        } catch (_) {}
        await _preloadSounds();
      }
      _initialized = true;
    } finally {
      _initializing = false;
    }
  }

  Future<void> _preloadSounds() async {
    final msgBytes = await _loadAssetBytes('assets/sounds/notify_message.wav');
    if (msgBytes != null && !_disposed) {
      _msgSoundPtr = _copyToNative(msgBytes);
      _msgSoundPath = await _writeTempSound('notify_message.wav', msgBytes);
    }

    final nudgeBytes = await _loadAssetBytes('assets/sounds/notify_nudge.wav');
    if (nudgeBytes != null && !_disposed) {
      _nudgeSoundPtr = _copyToNative(nudgeBytes);
      _nudgeSoundPath = await _writeTempSound('notify_nudge.wav', nudgeBytes);
    }
  }

  Future<Uint8List?> _loadAssetBytes(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      // Respect ByteData slice offset and length so RIFF header starts at byte 0.
      return Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _writeTempSound(String fileName, Uint8List bytes) async {
    try {
      final dir = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}BBBL${Platform.pathSeparator}sounds',
      );
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      if (!file.existsSync() || file.lengthSync() != bytes.length) {
        await file.writeAsBytes(bytes, flush: true);
      }
      return file.path;
    } catch (_) {
      return null;
    }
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
    if (!_initialized) {
      unawaited(initialize().then((_) {
        if (!_disposed) _playNow(urgent: urgent);
      }));
      return;
    }
    _playNow(urgent: urgent);
  }

  void _playNow({required bool urgent}) {
    if (!Platform.isWindows || _disposed) return;
    try {
      final playFn = _playSoundW;
      if (playFn != null) {
        // 1. Try instant zero-I/O in-memory WAV playback first
        final ptr = urgent ? (_nudgeSoundPtr ?? _msgSoundPtr) : _msgSoundPtr;
        if (ptr != null) {
          final ok = playFn(
            ptr.cast<Void>(),
            0,
            _sndMemory | _sndAsync | _sndNoDefault,
          );
          if (ok != 0) return;
        }

        // 2. Fallback: PlaySoundW from cached %TEMP%\BBBL\sounds\*.wav file
        final path = urgent ? (_nudgeSoundPath ?? _msgSoundPath) : _msgSoundPath;
        if (path != null && path.isNotEmpty) {
          final pathPtr = path.toNativeUtf16();
          try {
            final ok = playFn(
              pathPtr.cast<Void>(),
              0,
              _sndFilename | _sndAsync | _sndNoDefault,
            );
            if (ok != 0) return;
          } finally {
            calloc.free(pathPtr);
          }
        }
      }

      // 3. Final fallback: native Windows MessageBeep
      _messageBeep?.call(urgent ? _mbIconExclamation : _mbIconAsterisk);
    } catch (_) {
      try {
        _messageBeep?.call(urgent ? _mbIconExclamation : _mbIconAsterisk);
      } catch (_) {}
    }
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
