import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

// Native Win32 winmm.dll WaveIn & PlaySoundW FFI bindings (100% pure Dart, zero external packages).
typedef _WaveInGetNumDevsNative = Uint32 Function();
typedef _WaveInGetNumDevsDart = int Function();

typedef _WaveInGetDevCapsWNative = Uint32 Function(
  IntPtr uDeviceID,
  Pointer<Uint8> pwic,
  Uint32 cbwic,
);
typedef _WaveInGetDevCapsWDart = int Function(
  int uDeviceID,
  Pointer<Uint8> pwic,
  int cbwic,
);

typedef _WaveInOpenNative = Uint32 Function(
  Pointer<IntPtr> phwi,
  Uint32 uDeviceID,
  Pointer<Uint8> pwfx,
  IntPtr dwCallback,
  IntPtr dwInstance,
  Uint32 fdwOpen,
);
typedef _WaveInOpenDart = int Function(
  Pointer<IntPtr> phwi,
  int uDeviceID,
  Pointer<Uint8> pwfx,
  int dwCallback,
  int dwInstance,
  int fdwOpen,
);

typedef _WaveInPrepareHeaderNative = Uint32 Function(
  IntPtr hwi,
  Pointer<Uint8> pwh,
  Uint32 cbwh,
);
typedef _WaveInPrepareHeaderDart = int Function(
  int hwi,
  Pointer<Uint8> pwh,
  int cbwh,
);

typedef _WaveInAddBufferNative = Uint32 Function(
  IntPtr hwi,
  Pointer<Uint8> pwh,
  Uint32 cbwh,
);
typedef _WaveInAddBufferDart = int Function(
  int hwi,
  Pointer<Uint8> pwh,
  int cbwh,
);

typedef _WaveInStartNative = Uint32 Function(IntPtr hwi);
typedef _WaveInStartDart = int Function(int hwi);

typedef _WaveInStopNative = Uint32 Function(IntPtr hwi);
typedef _WaveInStopDart = int Function(int hwi);

typedef _WaveInResetNative = Uint32 Function(IntPtr hwi);
typedef _WaveInResetDart = int Function(int hwi);

typedef _WaveInUnprepareHeaderNative = Uint32 Function(
  IntPtr hwi,
  Pointer<Uint8> pwh,
  Uint32 cbwh,
);
typedef _WaveInUnprepareHeaderDart = int Function(
  int hwi,
  Pointer<Uint8> pwh,
  int cbwh,
);

typedef _WaveInCloseNative = Uint32 Function(IntPtr hwi);
typedef _WaveInCloseDart = int Function(int hwi);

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

enum MicHealthState {
  ready,
  noMicrophone,
  permissionDenied,
  recording,
  error,
}

class AudioInputDevice {
  const AudioInputDevice({
    required this.deviceId,
    required this.name,
  });

  final int deviceId;
  final String name;
}

class VoiceNoteResult {
  const VoiceNoteResult({
    required this.success,
    this.dataUri,
    this.wavBytes,
    this.durationSeconds = 0,
    this.waveform = const [],
    this.errorMessage,
  });

  final bool success;
  final String? dataUri;
  final Uint8List? wavBytes;
  final int durationSeconds;
  final List<double> waveform;
  final String? errorMessage;
}

class VoicePlaybackState {
  const VoicePlaybackState({
    this.playingMessageId,
    this.isPaused = false,
    this.progress = 0.0,
    this.elapsedSeconds = 0,
    this.speed = 1.0,
  });

  final String? playingMessageId;
  final bool isPaused;
  final double progress;
  final int elapsedSeconds;
  final double speed;

  bool get hasActiveMessage => playingMessageId != null;
  bool get isPlaying => playingMessageId != null && !isPaused;
}

Uint8List _buildWavInIsolate(Uint8List pcm) {
  const sampleRate = 11025;
  const channels = 1;
  const bitsPerSample = 16;
  const bytesPerSample = 2;
  final totalSize = 44 + pcm.length;
  final out = Uint8List(totalSize);
  final bd = ByteData.sublistView(out);
  out.setRange(0, 4, ascii.encode('RIFF'));
  bd.setUint32(4, 36 + pcm.length, Endian.little);
  out.setRange(8, 12, ascii.encode('WAVE'));
  out.setRange(12, 16, ascii.encode('fmt '));
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, channels, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * channels * bytesPerSample, Endian.little);
  bd.setUint16(32, channels * bytesPerSample, Endian.little);
  bd.setUint16(34, bitsPerSample, Endian.little);
  out.setRange(36, 40, ascii.encode('data'));
  bd.setUint32(40, pcm.length, Endian.little);
  out.setRange(44, totalSize, pcm);
  return out;
}

/// Pure native Windows Win32 Voice Message Recorder & Player (like Telegram Desktop).
/// Records compact 11025Hz 16-bit mono PCM WAV directly from the selected microphone
/// and plays back received/sent voice notes with Play/Pause, interactive waveform seeking,
/// and 1x / 1.5x / 2x playback speed.
class AudioSttService {
  static const int _sampleRate = 11025;
  static const int _bitsPerSample = 16;
  static const int _channels = 1;
  static const int _bytesPerSample = 2;
  static const int _maxRecordSeconds = 60;
  static const int _bufferBytes =
      _sampleRate * _bytesPerSample * _maxRecordSeconds;

  static const int _sndAsync = 0x0001;
  static const int _sndNoDefault = 0x0002;
  static const int _sndMemory = 0x0004;

  static const List<double> supportedSpeeds = <double>[1.0, 1.5, 2.0];

  MicHealthState _health = MicHealthState.ready;
  MicHealthState get health => _health;

  final _healthController = StreamController<MicHealthState>.broadcast();
  Stream<MicHealthState> get healthStream => _healthController.stream;

  void _setHealth(MicHealthState next) {
    _health = next;
    if (!_healthController.isClosed) {
      _healthController.add(next);
    }
  }

  String _statusDetail = 'Ready to record voice messages';
  String get statusDetail => _statusDetail;

  List<AudioInputDevice> _devices = const [];
  List<AudioInputDevice> get devices => _devices;

  bool _isRecording = false;
  bool get isRecording => _isRecording;

  DateTime? _recordStartedAt;
  final List<double> _capturedLevels = <double>[];

  final _levelController = StreamController<double>.broadcast();
  Stream<double> get levelStream => _levelController.stream;

  final _playbackController = StreamController<VoicePlaybackState>.broadcast();
  Stream<VoicePlaybackState> get playbackStream => _playbackController.stream;
  VoicePlaybackState _playbackState = const VoicePlaybackState();
  VoicePlaybackState get playbackState => _playbackState;

  double _playbackSpeed = 1.0;
  double get playbackSpeed => _playbackSpeed;

  // Cached active track for pause/resume/seek/speed switching
  String? _activeTrackId;
  Uint8List? _activeTrackWavBytes;
  int _activeTrackDurationSec = 1;

  // Active Win32 recording handles
  int _hWaveIn = 0;
  Pointer<Uint8>? _waveHdrPtr;
  Pointer<Uint8>? _pcmBufPtr;
  Timer? _levelPollTimer;

  // Active Win32 playback buffer
  Pointer<Uint8>? _playBufPtr;
  Timer? _playTimer;

  Future<List<AudioInputDevice>> refreshMicrophones() async {
    if (!Platform.isWindows) {
      _devices = const [
        AudioInputDevice(deviceId: -1, name: 'Default Microphone'),
      ];
      _setHealth(MicHealthState.ready);
      _statusDetail = 'Ready';
      return _devices;
    }

    final found = <AudioInputDevice>[
      const AudioInputDevice(deviceId: -1, name: 'System Default Microphone'),
    ];

    try {
      final winmm = DynamicLibrary.open('winmm.dll');
      final getNumDevs = winmm
          .lookupFunction<_WaveInGetNumDevsNative, _WaveInGetNumDevsDart>(
        'waveInGetNumDevs',
      );
      final getDevCaps = winmm
          .lookupFunction<_WaveInGetDevCapsWNative, _WaveInGetDevCapsWDart>(
        'waveInGetDevCapsW',
      );

      final count = getNumDevs();
      if (count == 0) {
        _devices = const [];
        _setHealth(MicHealthState.noMicrophone);
        _statusDetail =
            'No microphone detected. Plug in a microphone and click Refresh.';
        return _devices;
      }

      const capsSize = 84;
      final capsPtr = calloc<Uint8>(capsSize);
      try {
        for (int i = 0; i < count; i++) {
          final res = getDevCaps(i, capsPtr, capsSize);
          if (res == 0) {
            final namePtr = Pointer<Utf16>.fromAddress(capsPtr.address + 8);
            final name = namePtr.toDartString().trim();
            if (name.isNotEmpty) {
              found.add(AudioInputDevice(deviceId: i, name: name));
            }
          }
        }
      } finally {
        calloc.free(capsPtr);
      }

      _devices = found;
      _setHealth(MicHealthState.ready);
      _statusDetail =
          '${count == 1 ? '1 microphone' : '$count microphones'} ready';
    } catch (e) {
      _setHealth(MicHealthState.error);
      _statusDetail = 'Audio subsystem check failed: $e';
    }
    return _devices;
  }

  Future<void> openMicrophonePrivacySettings() async {
    if (!Platform.isWindows) return;
    try {
      await Process.start(
        'cmd',
        ['/c', 'start', '', 'ms-settings:privacy-microphone'],
        runInShell: false,
      );
    } catch (_) {}
  }

  Future<bool> startRecording({int deviceId = -1}) async {
    if (_isRecording) return true;
    stopPlayback();

    if (!Platform.isWindows) {
      _setHealth(MicHealthState.error);
      _statusDetail = 'Native voice recording is supported on Windows desktop.';
      return false;
    }

    if (_devices.isEmpty) {
      await refreshMicrophones();
      if (_devices.isEmpty) return false;
    }

    try {
      final winmm = DynamicLibrary.open('winmm.dll');
      final waveInOpen = winmm
          .lookupFunction<_WaveInOpenNative, _WaveInOpenDart>('waveInOpen');
      final waveInPrepareHeader = winmm.lookupFunction<
          _WaveInPrepareHeaderNative,
          _WaveInPrepareHeaderDart>('waveInPrepareHeader');
      final waveInAddBuffer = winmm
          .lookupFunction<_WaveInAddBufferNative, _WaveInAddBufferDart>(
        'waveInAddBuffer',
      );
      final waveInStart = winmm
          .lookupFunction<_WaveInStartNative, _WaveInStartDart>('waveInStart');

      final wfx = calloc<Uint8>(18);
      final wfxData = ByteData.sublistView(wfx.asTypedList(18));
      const blockAlign = _channels * (_bitsPerSample ~/ 8);
      const avgBytesPerSec = _sampleRate * blockAlign;
      wfxData.setUint16(0, 1, Endian.little);
      wfxData.setUint16(2, _channels, Endian.little);
      wfxData.setUint32(4, _sampleRate, Endian.little);
      wfxData.setUint32(8, avgBytesPerSec, Endian.little);
      wfxData.setUint16(12, blockAlign, Endian.little);
      wfxData.setUint16(14, _bitsPerSample, Endian.little);
      wfxData.setUint16(16, 0, Endian.little);

      final hwiPtr = calloc<IntPtr>();
      final uDeviceId = deviceId < 0 ? 0xFFFFFFFF : deviceId;
      final openRes = waveInOpen(hwiPtr, uDeviceId, wfx, 0, 0, 0);
      calloc.free(wfx);

      if (openRes != 0) {
        calloc.free(hwiPtr);
        if (openRes == 4 || openRes == 5 || openRes == 32) {
          _setHealth(MicHealthState.permissionDenied);
          _statusDetail =
              'Microphone access blocked or busy. Check Windows Mic Privacy.';
        } else {
          _setHealth(MicHealthState.error);
          _statusDetail = 'Could not open microphone (error $openRes).';
        }
        return false;
      }

      _hWaveIn = hwiPtr.value;
      calloc.free(hwiPtr);

      _pcmBufPtr = calloc<Uint8>(_bufferBytes);
      final hdrSize = sizeOf<IntPtr>() == 8 ? 48 : 32;
      _waveHdrPtr = calloc<Uint8>(hdrSize);
      final hdrBytes = _waveHdrPtr!.asTypedList(hdrSize);
      final hdrView = ByteData.sublistView(hdrBytes);

      if (sizeOf<IntPtr>() == 8) {
        hdrView.setUint64(0, _pcmBufPtr!.address, Endian.little);
        hdrView.setUint32(8, _bufferBytes, Endian.little);
      } else {
        hdrView.setUint32(0, _pcmBufPtr!.address, Endian.little);
        hdrView.setUint32(4, _bufferBytes, Endian.little);
      }

      waveInPrepareHeader(_hWaveIn, _waveHdrPtr!, hdrSize);
      waveInAddBuffer(_hWaveIn, _waveHdrPtr!, hdrSize);
      waveInStart(_hWaveIn);

      _isRecording = true;
      _recordStartedAt = DateTime.now();
      _capturedLevels.clear();
      _setHealth(MicHealthState.recording);
      _statusDetail = 'Recording voice message...';

      _levelPollTimer?.cancel();
      _levelPollTimer = Timer.periodic(const Duration(milliseconds: 90), (_) {
        if (!_isRecording || _pcmBufPtr == null || _recordStartedAt == null) {
          return;
        }
        final elapsedMs =
            DateTime.now().difference(_recordStartedAt!).inMilliseconds;
        final approxOffset = ((elapsedMs * _sampleRate * _bytesPerSample) ~/ 1000)
            .clamp(0, _bufferBytes - 512);
        final slice = _pcmBufPtr!.asTypedList(_bufferBytes);
        final start = max(0, approxOffset - 512);
        double sumSq = 0;
        int samples = 0;
        for (int i = start; i + 1 < start + 512 && i + 1 < _bufferBytes; i += 2) {
          int sample = slice[i] | (slice[i + 1] << 8);
          if (sample >= 32768) sample -= 65536;
          sumSq += sample * sample;
          samples++;
        }
        final rms = samples > 0 ? sqrt(sumSq / samples) / 32768.0 : 0.0;
        final lvl = (rms * 5.2).clamp(0.08, 1.0);
        _capturedLevels.add(lvl);
        if (!_levelController.isClosed) {
          _levelController.add(lvl);
        }
      });

      return true;
    } catch (e) {
      _cleanupRecordingHandles();
      _setHealth(MicHealthState.error);
      _statusDetail = 'Recording failed: $e';
      return false;
    }
  }

  /// Stops recording and discards audio.
  void cancelRecording() {
    if (!_isRecording) return;
    _isRecording = false;
    _levelPollTimer?.cancel();
    _levelPollTimer = null;
    if (!_levelController.isClosed) {
      _levelController.add(0.0);
    }
    _cleanupRecordingHandles();
    _setHealth(MicHealthState.ready);
    _statusDetail = 'Ready to record voice messages';
  }

  /// Stops recording and encodes the WAV file off the UI thread.
  Future<VoiceNoteResult> stopRecordingAsVoiceNoteAsync() async {
    if (!_isRecording ||
        _hWaveIn == 0 ||
        _waveHdrPtr == null ||
        _pcmBufPtr == null) {
      return const VoiceNoteResult(
        success: false,
        errorMessage: 'Not currently recording.',
      );
    }

    _isRecording = false;
    _levelPollTimer?.cancel();
    _levelPollTimer = null;
    if (!_levelController.isClosed) {
      _levelController.add(0.0);
    }

    Uint8List pcmBytes = Uint8List(0);
    try {
      final winmm = DynamicLibrary.open('winmm.dll');
      final waveInStop = winmm
          .lookupFunction<_WaveInStopNative, _WaveInStopDart>('waveInStop');
      final waveInReset = winmm
          .lookupFunction<_WaveInResetNative, _WaveInResetDart>('waveInReset');

      waveInStop(_hWaveIn);
      waveInReset(_hWaveIn);

      final hdrSize = sizeOf<IntPtr>() == 8 ? 48 : 32;
      final hdrView = ByteData.sublistView(_waveHdrPtr!.asTypedList(hdrSize));
      final bytesRecordedOffset = sizeOf<IntPtr>() == 8 ? 12 : 8;
      final recordedLen = hdrView
          .getUint32(bytesRecordedOffset, Endian.little)
          .clamp(0, _bufferBytes);
      if (recordedLen > 0) {
        pcmBytes = Uint8List.fromList(_pcmBufPtr!.asTypedList(recordedLen));
      }
    } finally {
      _cleanupRecordingHandles();
    }

    _setHealth(MicHealthState.ready);
    _statusDetail = 'Ready to record voice messages';

    if (pcmBytes.length < 2200) {
      return const VoiceNoteResult(
        success: false,
        errorMessage: 'Voice note too short. Speak a little longer.',
      );
    }

    final durationSec =
        max(1, (pcmBytes.length / (_sampleRate * _bytesPerSample)).round());
    final wavBytes = await compute(_buildWavInIsolate, pcmBytes);
    final waveform = _downsampleWaveform(_capturedLevels, 28);

    return VoiceNoteResult(
      success: true,
      wavBytes: wavBytes,
      dataUri: 'data:audio/wav;base64,${base64Encode(wavBytes)}',
      durationSeconds: durationSec,
      waveform: waveform,
    );
  }

  /// Synchronous wrapper kept for backward compatibility.
  VoiceNoteResult stopRecordingAsVoiceNote() {
    if (!_isRecording ||
        _hWaveIn == 0 ||
        _waveHdrPtr == null ||
        _pcmBufPtr == null) {
      return const VoiceNoteResult(
        success: false,
        errorMessage: 'Not currently recording.',
      );
    }

    _isRecording = false;
    _levelPollTimer?.cancel();
    _levelPollTimer = null;
    if (!_levelController.isClosed) {
      _levelController.add(0.0);
    }

    Uint8List pcmBytes = Uint8List(0);
    try {
      final winmm = DynamicLibrary.open('winmm.dll');
      final waveInStop = winmm
          .lookupFunction<_WaveInStopNative, _WaveInStopDart>('waveInStop');
      final waveInReset = winmm
          .lookupFunction<_WaveInResetNative, _WaveInResetDart>('waveInReset');

      waveInStop(_hWaveIn);
      waveInReset(_hWaveIn);

      final hdrSize = sizeOf<IntPtr>() == 8 ? 48 : 32;
      final hdrView = ByteData.sublistView(_waveHdrPtr!.asTypedList(hdrSize));
      final bytesRecordedOffset = sizeOf<IntPtr>() == 8 ? 12 : 8;
      final recordedLen = hdrView
          .getUint32(bytesRecordedOffset, Endian.little)
          .clamp(0, _bufferBytes);
      if (recordedLen > 0) {
        pcmBytes = Uint8List.fromList(_pcmBufPtr!.asTypedList(recordedLen));
      }
    } finally {
      _cleanupRecordingHandles();
    }

    _setHealth(MicHealthState.ready);
    _statusDetail = 'Ready to record voice messages';

    if (pcmBytes.length < 2200) {
      return const VoiceNoteResult(
        success: false,
        errorMessage: 'Voice note too short. Speak a little longer.',
      );
    }

    final durationSec =
        max(1, (pcmBytes.length / (_sampleRate * _bytesPerSample)).round());
    final wavBytes = _buildWavInIsolate(pcmBytes);
    final waveform = _downsampleWaveform(_capturedLevels, 28);

    return VoiceNoteResult(
      success: true,
      wavBytes: wavBytes,
      dataUri: 'data:audio/wav;base64,${base64Encode(wavBytes)}',
      durationSeconds: durationSec,
      waveform: waveform,
    );
  }

  /// Toggles Play / Pause for a voice message given its data URI.
  void togglePlayVoiceNote({
    required String messageId,
    required String dataUri,
    required int durationSeconds,
  }) {
    if (_playbackState.playingMessageId == messageId) {
      if (_playbackState.isPlaying) {
        pausePlayback();
      } else {
        resumePlayback();
      }
      return;
    }
    try {
      final comma = dataUri.indexOf(',');
      final rawB64 = comma >= 0 ? dataUri.substring(comma + 1) : dataUri;
      final wavBytes = base64Decode(rawB64);
      togglePlayVoiceNoteBytes(
        messageId: messageId,
        wavBytes: wavBytes,
        durationSeconds: durationSeconds,
      );
    } catch (_) {
      stopPlayback();
    }
  }

  /// Toggles Play / Pause for a voice message given raw WAV bytes.
  void togglePlayVoiceNoteBytes({
    required String messageId,
    required Uint8List wavBytes,
    required int durationSeconds,
  }) {
    if (_playbackState.playingMessageId == messageId) {
      if (_playbackState.isPlaying) {
        pausePlayback();
      } else {
        resumePlayback();
      }
      return;
    }
    if (wavBytes.length < 44) return;
    _activeTrackId = messageId;
    _activeTrackWavBytes = wavBytes;
    _activeTrackDurationSec = max(1, durationSeconds);
    _startPlaybackFromFraction(0.0);
  }

  /// Pauses active voice playback while keeping current progress for resume.
  void pausePlayback() {
    if (!_playbackState.isPlaying) return;
    _stopNativeAudioOnly();
    _playbackState = VoicePlaybackState(
      playingMessageId: _playbackState.playingMessageId,
      isPaused: true,
      progress: _playbackState.progress,
      elapsedSeconds: _playbackState.elapsedSeconds,
      speed: _playbackSpeed,
    );
    _emitPlaybackState();
  }

  /// Resumes paused voice playback from its exact progress position.
  void resumePlayback() {
    if (_activeTrackId == null || _activeTrackWavBytes == null) return;
    final resumeFrac = _playbackState.progress >= 0.98
        ? 0.0
        : _playbackState.progress.clamp(0.0, 0.99);
    _startPlaybackFromFraction(resumeFrac);
  }

  /// Seeks to a normalized position `0.0..1.0` inside the voice message.
  /// If a different message is tapped on its waveform, loads and starts playing from that point.
  void seekVoiceNote({
    required String messageId,
    required double fraction,
    Uint8List? wavBytes,
    String? dataUri,
    int? durationSeconds,
  }) {
    final clamped = fraction.clamp(0.0, 0.98);
    if (_activeTrackId != messageId) {
      Uint8List? bytes = wavBytes;
      if (bytes == null && dataUri != null && dataUri.isNotEmpty) {
        try {
          final comma = dataUri.indexOf(',');
          final rawB64 = comma >= 0 ? dataUri.substring(comma + 1) : dataUri;
          bytes = base64Decode(rawB64);
        } catch (_) {}
      }
      if (bytes == null || bytes.length < 44) return;
      _activeTrackId = messageId;
      _activeTrackWavBytes = bytes;
      _activeTrackDurationSec = max(1, durationSeconds ?? 1);
      _startPlaybackFromFraction(clamped);
      return;
    }

    if (_playbackState.isPlaying) {
      _startPlaybackFromFraction(clamped);
    } else {
      _playbackState = VoicePlaybackState(
        playingMessageId: messageId,
        isPaused: true,
        progress: clamped,
        elapsedSeconds: (clamped * _activeTrackDurationSec).round(),
        speed: _playbackSpeed,
      );
      _emitPlaybackState();
    }
  }

  /// Cycles playback speed `1.0x -> 1.5x -> 2.0x -> 1.0x` and restarts seamlessly if playing.
  double cyclePlaybackSpeed() {
    final idx = supportedSpeeds.indexWhere((s) => (s - _playbackSpeed).abs() < 0.05);
    _playbackSpeed = supportedSpeeds[(idx + 1) % supportedSpeeds.length];
    if (_playbackState.isPlaying && _activeTrackId != null) {
      _startPlaybackFromFraction(_playbackState.progress.clamp(0.0, 0.98));
    } else {
      _playbackState = VoicePlaybackState(
        playingMessageId: _playbackState.playingMessageId,
        isPaused: _playbackState.isPaused,
        progress: _playbackState.progress,
        elapsedSeconds: _playbackState.elapsedSeconds,
        speed: _playbackSpeed,
      );
      _emitPlaybackState();
    }
    return _playbackSpeed;
  }

  /// Slices a PCM WAV starting at [startFraction] and adjusts header sample rate for [speed].
  Uint8List _sliceAndSpeedWav(
    Uint8List originalWav,
    double startFraction,
    double speed,
  ) {
    if (originalWav.length <= 44) return originalWav;
    try {
      final bd = ByteData.sublistView(originalWav);
      final channels = bd.getUint16(22, Endian.little).clamp(1, 2);
      final origRate = bd.getUint32(24, Endian.little).clamp(4000, 96000);
      final bitsPerSample = bd.getUint16(34, Endian.little).clamp(8, 32);
      final blockAlign = max(1, channels * (bitsPerSample ~/ 8));

      // Locate 'data' chunk offset safely (standard is 44)
      int dataOffset = 44;
      int dataLength = originalWav.length - 44;
      int pos = 12;
      while (pos + 8 <= originalWav.length) {
        final chunkId = ascii.decode(
          originalWav.sublist(pos, pos + 4),
          allowInvalid: true,
        );
        final chunkSize = bd.getUint32(pos + 4, Endian.little);
        if (chunkId == 'data') {
          dataOffset = pos + 8;
          dataLength = min(chunkSize, originalWav.length - dataOffset);
          break;
        }
        pos += 8 + chunkSize;
      }

      if (dataLength <= blockAlign) return originalWav;

      final rawSkip = (dataLength * startFraction.clamp(0.0, 0.98)).floor();
      final alignedSkip = (rawSkip ~/ blockAlign) * blockAlign;
      final slicedPcm = Uint8List.sublistView(
        originalWav,
        dataOffset + alignedSkip,
        dataOffset + dataLength,
      );

      final scaledRate = (origRate * speed).round().clamp(4000, 192000);
      final out = Uint8List(44 + slicedPcm.length);
      final outBd = ByteData.sublistView(out);
      out.setRange(0, 4, ascii.encode('RIFF'));
      outBd.setUint32(4, 36 + slicedPcm.length, Endian.little);
      out.setRange(8, 12, ascii.encode('WAVE'));
      out.setRange(12, 16, ascii.encode('fmt '));
      outBd.setUint32(16, 16, Endian.little);
      outBd.setUint16(20, 1, Endian.little);
      outBd.setUint16(22, channels, Endian.little);
      outBd.setUint32(24, scaledRate, Endian.little);
      outBd.setUint32(28, scaledRate * blockAlign, Endian.little);
      outBd.setUint16(32, blockAlign, Endian.little);
      outBd.setUint16(34, bitsPerSample, Endian.little);
      out.setRange(36, 40, ascii.encode('data'));
      outBd.setUint32(40, slicedPcm.length, Endian.little);
      out.setRange(44, out.length, slicedPcm);
      return out;
    } catch (_) {
      return originalWav;
    }
  }

  void _startPlaybackFromFraction(double startFraction) {
    _stopNativeAudioOnly();
    final msgId = _activeTrackId;
    final wav = _activeTrackWavBytes;
    if (msgId == null || wav == null || wav.length < 44) return;
    if (!Platform.isWindows) return;

    try {
      final prepared = _sliceAndSpeedWav(wav, startFraction, _playbackSpeed);
      _playBufPtr = calloc<Uint8>(prepared.length);
      _playBufPtr!.asTypedList(prepared.length).setAll(0, prepared);

      final winmm = DynamicLibrary.open('winmm.dll');
      final playSoundW = winmm
          .lookupFunction<_PlaySoundWNative, _PlaySoundWDart>('PlaySoundW');
      final playedMem = playSoundW(
        _playBufPtr!.cast<Void>(),
        0,
        _sndMemory | _sndAsync | _sndNoDefault,
      );
      if (playedMem == 0) {
        try {
          final dir = Directory(
            '${Directory.systemTemp.path}${Platform.pathSeparator}BBBL${Platform.pathSeparator}sounds',
          );
          if (!dir.existsSync()) dir.createSync(recursive: true);
          final tmpFile = File('${dir.path}${Platform.pathSeparator}voice_play.wav');
          tmpFile.writeAsBytesSync(prepared, flush: true);
          final pathPtr = tmpFile.path.toNativeUtf16();
          try {
            playSoundW(pathPtr.cast<Void>(), 0, 0x00020000 | _sndAsync | _sndNoDefault);
          } finally {
            calloc.free(pathPtr);
          }
        } catch (_) {}
      }

      final startedAt = DateTime.now();
      final totalAudioMs = max(1000, _activeTrackDurationSec * 1000);
      final baseOffsetMs = (totalAudioMs * startFraction).round();

      _playbackState = VoicePlaybackState(
        playingMessageId: msgId,
        isPaused: false,
        progress: startFraction.clamp(0.0, 1.0),
        elapsedSeconds: baseOffsetMs ~/ 1000,
        speed: _playbackSpeed,
      );
      _emitPlaybackState();

      _playTimer = Timer.periodic(const Duration(milliseconds: 65), (_) {
        final wallElapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
        final audioPosMs =
            baseOffsetMs + (wallElapsedMs * _playbackSpeed).round();
        if (audioPosMs >= totalAudioMs) {
          stopPlayback();
          return;
        }
        _playbackState = VoicePlaybackState(
          playingMessageId: msgId,
          isPaused: false,
          progress: (audioPosMs / totalAudioMs).clamp(0.0, 1.0),
          elapsedSeconds: audioPosMs ~/ 1000,
          speed: _playbackSpeed,
        );
        _emitPlaybackState();
      });
    } catch (_) {
      stopPlayback();
    }
  }

  void _stopNativeAudioOnly() {
    _playTimer?.cancel();
    _playTimer = null;
    if (Platform.isWindows && _playBufPtr != null) {
      try {
        final winmm = DynamicLibrary.open('winmm.dll');
        final playSoundW = winmm
            .lookupFunction<_PlaySoundWNative, _PlaySoundWDart>('PlaySoundW');
        playSoundW(nullptr, 0, 0);
      } catch (_) {}
      calloc.free(_playBufPtr!);
      _playBufPtr = null;
    }
  }

  void _emitPlaybackState() {
    if (!_playbackController.isClosed) {
      _playbackController.add(_playbackState);
    }
  }

  void stopPlayback() {
    _stopNativeAudioOnly();
    _activeTrackId = null;
    _activeTrackWavBytes = null;
    if (_playbackState.hasActiveMessage) {
      _playbackState = VoicePlaybackState(speed: _playbackSpeed);
      _emitPlaybackState();
    }
  }

  List<double> _downsampleWaveform(List<double> src, int targetBars) {
    if (src.isEmpty) {
      return List<double>.filled(targetBars, 0.35);
    }
    final out = <double>[];
    for (int i = 0; i < targetBars; i++) {
      final start = (i * src.length) ~/ targetBars;
      final end = max(start + 1, ((i + 1) * src.length) ~/ targetBars);
      double peak = 0.15;
      for (int j = start; j < end && j < src.length; j++) {
        if (src[j] > peak) peak = src[j];
      }
      out.add(peak.clamp(0.15, 1.0));
    }
    return out;
  }

  void _cleanupRecordingHandles() {
    if (_hWaveIn != 0) {
      try {
        final winmm = DynamicLibrary.open('winmm.dll');
        final unprep = winmm.lookupFunction<_WaveInUnprepareHeaderNative,
            _WaveInUnprepareHeaderDart>('waveInUnprepareHeader');
        final close = winmm
            .lookupFunction<_WaveInCloseNative, _WaveInCloseDart>('waveInClose');
        if (_waveHdrPtr != null) {
          final hdrSize = sizeOf<IntPtr>() == 8 ? 48 : 32;
          unprep(_hWaveIn, _waveHdrPtr!, hdrSize);
        }
        close(_hWaveIn);
      } catch (_) {}
      _hWaveIn = 0;
    }
    if (_waveHdrPtr != null) {
      calloc.free(_waveHdrPtr!);
      _waveHdrPtr = null;
    }
    if (_pcmBufPtr != null) {
      calloc.free(_pcmBufPtr!);
      _pcmBufPtr = null;
    }
  }

  void dispose() {
    cancelRecording();
    stopPlayback();
    _levelController.close();
    _healthController.close();
    _playbackController.close();
  }
}
