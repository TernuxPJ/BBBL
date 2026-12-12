import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

// Native Win32 winmm.dll & advapi32.dll signatures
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

typedef _WaveInSimpleNative = Uint32 Function(IntPtr hwi);
typedef _WaveInSimpleDart = int Function(int hwi);

typedef _RegGetValueWNative = Int32 Function(
  IntPtr hkey,
  Pointer<Utf16> lpSubKey,
  Pointer<Utf16> lpValue,
  Uint32 dwFlags,
  Pointer<Uint32> pdwType,
  Pointer<Void> pvData,
  Pointer<Uint32> pcbData,
);
typedef _RegGetValueWDart = int Function(
  int hkey,
  Pointer<Utf16> lpSubKey,
  Pointer<Utf16> lpValue,
  int dwFlags,
  Pointer<Uint32> pdwType,
  Pointer<Void> pvData,
  Pointer<Uint32> pcbData,
);

enum MicHealthState {
  ready,
  noMicrophone,
  permissionDenied,
  recording,
  transcribing,
  error,
}

class AudioInputDevice {
  const AudioInputDevice({
    required this.deviceId,
    required this.name,
    required this.channels,
  });

  final int deviceId; // -1 = WAVE_MAPPER (System Default), 0..N = specific device
  final String name;
  final int channels;
}

class SttResult {
  const SttResult({
    required this.success,
    required this.transcript,
    this.errorMessage,
  });

  final bool success;
  final String transcript;
  final String? errorMessage;
}

/// Complete Windows Microphone Finder, Detector, Permission Checker, PCM Recorder,
/// and English (`en-US`) / Persian (`fa-IR`) Speech-to-Text engine.
class AudioSttService {
  static const int _sampleRate = 16000;
  static const int _channels = 1;
  static const int _bitsPerSample = 16;
  static const int _bytesPerSample = _bitsPerSample ~/ 8;
  static const int _chunkMs = 120;
  static const int _chunkBytes = (_sampleRate * _channels * _bytesPerSample * _chunkMs) ~/ 1000;
  static const int _bufferCount = 4;

  static const int _waveMapper = 0xFFFFFFFF;
  static const int _whdrDone = 0x00000001;
  static const int _hkeyCurrentUser = 0x80000001;
  static const int _rrfRtRegSz = 0x00000002;

  List<AudioInputDevice> _devices = const [];
  List<AudioInputDevice> get devices => _devices;

  MicHealthState _health = MicHealthState.ready;
  MicHealthState get health => _health;

  String _statusDetail = 'Ready';
  String get statusDetail => _statusDetail;

  bool _isRecording = false;
  bool get isRecording => _isRecording;

  double _inputLevel = 0.0;
  double get inputLevel => _inputLevel;

  final _levelController = StreamController<double>.broadcast();
  Stream<double> get levelStream => _levelController.stream;

  final _healthController = StreamController<MicHealthState>.broadcast();
  Stream<MicHealthState> get healthStream => _healthController.stream;

  // Active recording handles
  int _hWaveIn = 0;
  Timer? _drainTimer;
  final List<Pointer<Uint8>> _hdrPtrs = <Pointer<Uint8>>[];
  final List<Pointer<Uint8>> _bufPtrs = <Pointer<Uint8>>[];
  final BytesBuilder _recordedPcm = BytesBuilder(copy: false);

  /// Discovers all connected Windows audio input devices & checks Windows microphone privacy permission.
  Future<List<AudioInputDevice>> refreshMicrophones() async {
    final found = <AudioInputDevice>[
      const AudioInputDevice(
        deviceId: -1,
        name: 'System Default Microphone',
        channels: 1,
      ),
    ];

    if (!Platform.isWindows) {
      _devices = found;
      _setHealth(MicHealthState.ready, 'Ready');
      return _devices;
    }

    final permitted = checkWindowsMicPermission();
    final hardwareDevices = _enumerateWin32WaveInDevices();
    found.addAll(hardwareDevices);
    _devices = found;

    if (!permitted) {
      _setHealth(
        MicHealthState.permissionDenied,
        'Windows microphone access is disabled in Privacy Settings.',
      );
    } else if (hardwareDevices.isEmpty) {
      _setHealth(
        MicHealthState.noMicrophone,
        'No microphone detected. Plug in a mic and click Refresh.',
      );
    } else {
      _setHealth(
        MicHealthState.ready,
        '${hardwareDevices.length} microphone${hardwareDevices.length == 1 ? '' : 's'} ready',
      );
    }

    return _devices;
  }

  /// Checks Windows 10/11 microphone privacy consent in HKCU Registry.
  bool checkWindowsMicPermission() {
    if (!Platform.isWindows) return true;
    try {
      final advapi32 = DynamicLibrary.open('advapi32.dll');
      final regGetValueW =
          advapi32.lookupFunction<_RegGetValueWNative, _RegGetValueWDart>('RegGetValueW');

      final subKey =
          r'SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone'
              .toNativeUtf16();
      final valueName = 'Value'.toNativeUtf16();
      final dataBuf = calloc<Uint16>(64);
      final cbData = calloc<Uint32>()..value = 128;

      try {
        final status = regGetValueW(
          _hkeyCurrentUser,
          subKey,
          valueName,
          _rrfRtRegSz,
          nullptr,
          dataBuf.cast<Void>(),
          cbData,
        );
        if (status == 0) {
          final val = dataBuf.cast<Utf16>().toDartString().trim().toLowerCase();
          if (val == 'deny') return false;
        }
      } finally {
        calloc.free(subKey);
        calloc.free(valueName);
        calloc.free(dataBuf);
        calloc.free(cbData);
      }
    } catch (_) {}
    return true;
  }

  /// Opens Windows Privacy -> Microphone settings directly so the user can grant access in 1 click.
  Future<void> openMicrophonePrivacySettings() async {
    final uri = Uri.parse('ms-settings:privacy-microphone');
    try {
      await launchUrl(uri);
    } catch (_) {}
  }

  List<AudioInputDevice> _enumerateWin32WaveInDevices() {
    final list = <AudioInputDevice>[];
    try {
      final winmm = DynamicLibrary.open('winmm.dll');
      final getNumDevs =
          winmm.lookupFunction<_WaveInGetNumDevsNative, _WaveInGetNumDevsDart>('waveInGetNumDevs');
      final getDevCapsW = winmm.lookupFunction<_WaveInGetDevCapsWNative, _WaveInGetDevCapsWDart>(
        'waveInGetDevCapsW',
      );

      final count = getNumDevs();
      // WAVEINCAPSW: 80 bytes total; szPname[32] (UTF-16) at offset 8; wChannels at offset 76.
      const capsSize = 80;
      final capsPtr = calloc<Uint8>(capsSize);
      try {
        for (var i = 0; i < count; i++) {
          final mmRes = getDevCapsW(i, capsPtr, capsSize);
          if (mmRes == 0) {
            final namePtr = Pointer<Utf16>.fromAddress(capsPtr.address + 8);
            final name = namePtr.toDartString().trim();
            final channels = Pointer<Uint16>.fromAddress(capsPtr.address + 76).value;
            list.add(
              AudioInputDevice(
                deviceId: i,
                name: name.isEmpty ? 'Microphone #${i + 1}' : name,
                channels: channels > 0 ? channels : 1,
              ),
            );
          }
        }
      } finally {
        calloc.free(capsPtr);
      }
    } catch (_) {}
    return list;
  }

  /// Starts native Win32 16kHz mono PCM capture from the selected microphone.
  Future<bool> startRecording({int deviceId = -1}) async {
    if (_isRecording) return true;
    await refreshMicrophones();

    if (_health == MicHealthState.permissionDenied ||
        _health == MicHealthState.noMicrophone) {
      return false;
    }
    if (!Platform.isWindows) {
      _setHealth(MicHealthState.error, 'Native Win32 mic capture is Windows-only.');
      return false;
    }

    try {
      final winmm = DynamicLibrary.open('winmm.dll');
      final waveInOpen = winmm.lookupFunction<_WaveInOpenNative, _WaveInOpenDart>('waveInOpen');
      final waveInPrepare =
          winmm.lookupFunction<_WaveInPrepareHeaderNative, _WaveInPrepareHeaderDart>(
        'waveInPrepareHeader',
      );
      final waveInAddBuffer =
          winmm.lookupFunction<_WaveInAddBufferNative, _WaveInAddBufferDart>('waveInAddBuffer');
      final waveInStart =
          winmm.lookupFunction<_WaveInSimpleNative, _WaveInSimpleDart>('waveInStart');

      // Build WAVEFORMATEX (18 bytes)
      final wfx = calloc<Uint8>(18);
      final wfxView = wfx.asTypedList(18).buffer.asByteData();
      wfxView.setUint16(0, 1, Endian.little); // WAVE_FORMAT_PCM
      wfxView.setUint16(2, _channels, Endian.little);
      wfxView.setUint32(4, _sampleRate, Endian.little);
      wfxView.setUint32(8, _sampleRate * _channels * _bytesPerSample, Endian.little);
      wfxView.setUint16(12, _channels * _bytesPerSample, Endian.little);
      wfxView.setUint16(14, _bitsPerSample, Endian.little);
      wfxView.setUint16(16, 0, Endian.little);

      final phwi = calloc<IntPtr>();
      final targetDev = deviceId < 0 ? _waveMapper : deviceId;
      final openRes = waveInOpen(phwi, targetDev, wfx, 0, 0, 0);
      final handle = phwi.value;
      calloc.free(wfx);
      calloc.free(phwi);

      if (openRes != 0 || handle == 0) {
        _setHealth(
          MicHealthState.permissionDenied,
          'Could not open microphone (WinMM code $openRes). Check Windows Privacy settings.',
        );
        return false;
      }

      _hWaveIn = handle;
      _recordedPcm.clear();
      _hdrPtrs.clear();
      _bufPtrs.clear();

      // Allocate ring buffers (WAVEHDR is 48 bytes on x64 Windows)
      const hdrSize = 48;
      for (var i = 0; i < _bufferCount; i++) {
        final buf = calloc<Uint8>(_chunkBytes);
        final hdr = calloc<Uint8>(hdrSize);
        final hdrData = hdr.asTypedList(hdrSize).buffer.asByteData();
        hdrData.setUint64(0, buf.address, Endian.little); // lpData
        hdrData.setUint32(8, _chunkBytes, Endian.little); // dwBufferLength
        hdrData.setUint32(12, 0, Endian.little); // dwBytesRecorded
        hdrData.setUint32(24, 0, Endian.little); // dwFlags

        waveInPrepare(_hWaveIn, hdr, hdrSize);
        waveInAddBuffer(_hWaveIn, hdr, hdrSize);
        _bufPtrs.add(buf);
        _hdrPtrs.add(hdr);
      }

      final startRes = waveInStart(_hWaveIn);
      if (startRes != 0) {
        _cleanupWin32Capture();
        _setHealth(MicHealthState.error, 'Failed to start recording (code $startRes).');
        return false;
      }

      _isRecording = true;
      _setHealth(MicHealthState.recording, 'Listening...');
      _drainTimer = Timer.periodic(const Duration(milliseconds: 50), (_) => _drainCompletedBuffers());
      return true;
    } catch (e) {
      _cleanupWin32Capture();
      _setHealth(MicHealthState.error, 'Microphone error: $e');
      return false;
    }
  }

  void _drainCompletedBuffers() {
    if (!_isRecording || _hWaveIn == 0) return;
    try {
      final winmm = DynamicLibrary.open('winmm.dll');
      final waveInAddBuffer =
          winmm.lookupFunction<_WaveInAddBufferNative, _WaveInAddBufferDart>('waveInAddBuffer');
      const hdrSize = 48;

      for (var i = 0; i < _hdrPtrs.length; i++) {
        final hdr = _hdrPtrs[i];
        final hdrData = hdr.asTypedList(hdrSize).buffer.asByteData();
        final flags = hdrData.getUint32(24, Endian.little);
        if ((flags & _whdrDone) != 0) {
          final bytesRecorded = hdrData.getUint32(12, Endian.little);
          if (bytesRecorded > 0 && bytesRecorded <= _chunkBytes) {
            final chunk = Uint8List.fromList(_bufPtrs[i].asTypedList(bytesRecorded));
            _recordedPcm.add(chunk);
            _emitLevel(chunk);
          }
          // Re-queue buffer for continuous capture
          hdrData.setUint32(12, 0, Endian.little);
          hdrData.setUint32(24, flags & ~_whdrDone, Endian.little);
          waveInAddBuffer(_hWaveIn, hdr, hdrSize);
        }
      }
    } catch (_) {}
  }

  void _emitLevel(Uint8List pcm16) {
    if (pcm16.length < 2) return;
    final bd = ByteData.sublistView(pcm16);
    var sumSq = 0.0;
    final sampleCount = pcm16.length ~/ 2;
    for (var i = 0; i < sampleCount; i++) {
      final sample = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sumSq += sample * sample;
    }
    final rms = math.sqrt(sumSq / math.max(1, sampleCount));
    _inputLevel = (rms * 3.8).clamp(0.0, 1.0);
    _levelController.add(_inputLevel);
  }

  /// Stops recording and transcribes the captured audio in the requested language (`en-US` or `fa-IR`).
  Future<SttResult> stopAndTranscribe({required String languageCode}) async {
    if (!_isRecording) {
      return const SttResult(success: false, transcript: '', errorMessage: 'Not recording.');
    }

    _drainTimer?.cancel();
    _drainTimer = null;
    _drainCompletedBuffers();
    _isRecording = false;
    _inputLevel = 0.0;
    _levelController.add(0.0);

    _cleanupWin32Capture();

    final pcmBytes = _recordedPcm.takeBytes();
    if (pcmBytes.length < 1600) {
      _setHealth(MicHealthState.ready, 'Ready');
      return const SttResult(
        success: false,
        transcript: '',
        errorMessage: 'Audio was too short. Hold or speak for at least 1 second.',
      );
    }

    _setHealth(MicHealthState.transcribing, 'Transcribing ($languageCode)...');
    final wavBytes = _wrapPcmAsWav(pcmBytes);

    try {
      final transcript = await _transcribeWav(wavBytes, languageCode);
      _setHealth(MicHealthState.ready, 'Ready');
      if (transcript.trim().isEmpty) {
        return const SttResult(
          success: false,
          transcript: '',
          errorMessage: 'No speech recognized. Try speaking closer to the microphone.',
        );
      }
      return SttResult(success: true, transcript: transcript.trim());
    } catch (e) {
      _setHealth(MicHealthState.ready, 'Ready');
      return SttResult(
        success: false,
        transcript: '',
        errorMessage: 'Speech-to-Text failed: $e',
      );
    }
  }

  void cancelRecording() {
    _drainTimer?.cancel();
    _drainTimer = null;
    _isRecording = false;
    _inputLevel = 0.0;
    _levelController.add(0.0);
    _cleanupWin32Capture();
    _recordedPcm.clear();
    _setHealth(MicHealthState.ready, 'Ready');
  }

  void _cleanupWin32Capture() {
    if (_hWaveIn != 0) {
      try {
        final winmm = DynamicLibrary.open('winmm.dll');
        final waveInStop =
            winmm.lookupFunction<_WaveInSimpleNative, _WaveInSimpleDart>('waveInStop');
        final waveInReset =
            winmm.lookupFunction<_WaveInSimpleNative, _WaveInSimpleDart>('waveInReset');
        final waveInUnprepare =
            winmm.lookupFunction<_WaveInPrepareHeaderNative, _WaveInPrepareHeaderDart>(
          'waveInUnprepareHeader',
        );
        final waveInClose =
            winmm.lookupFunction<_WaveInSimpleNative, _WaveInSimpleDart>('waveInClose');

        waveInStop(_hWaveIn);
        waveInReset(_hWaveIn);
        for (final hdr in _hdrPtrs) {
          waveInUnprepare(_hWaveIn, hdr, 48);
        }
        waveInClose(_hWaveIn);
      } catch (_) {}
      _hWaveIn = 0;
    }
    for (final hdr in _hdrPtrs) {
      calloc.free(hdr);
    }
    for (final buf in _bufPtrs) {
      calloc.free(buf);
    }
    _hdrPtrs.clear();
    _bufPtrs.clear();
  }

  /// Wraps 16kHz 16-bit mono PCM bytes with a standard 44-byte RIFF/WAVE header.
  Uint8List _wrapPcmAsWav(Uint8List pcm) {
    final header = ByteData(44);
    final dataSize = pcm.length;
    final byteRate = _sampleRate * _channels * _bytesPerSample;

    // 'RIFF'
    header.setUint32(0, 0x52494646, Endian.big);
    header.setUint32(4, 36 + dataSize, Endian.little);
    // 'WAVE'
    header.setUint32(8, 0x57415645, Endian.big);
    // 'fmt '
    header.setUint32(12, 0x666D7420, Endian.big);
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, _channels, Endian.little);
    header.setUint32(24, _sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, _channels * _bytesPerSample, Endian.little);
    header.setUint16(34, _bitsPerSample, Endian.little);
    // 'data'
    header.setUint32(36, 0x64617461, Endian.big);
    header.setUint32(40, dataSize, Endian.little);

    final out = Uint8List(44 + dataSize);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataSize, pcm);
    return out;
  }

  /// Sends WAV audio to Speech Recognition supporting both `en-US` and `fa-IR`.
  Future<String> _transcribeWav(Uint8List wavBytes, String lang) async {
    final normalizedLang = lang == 'fa-IR' ? 'fa-IR' : 'en-US';
    // Use standard public web speech recognize endpoint for zero-key desktop STT
    final webSpeechUri = Uri.parse(
      'https://www.google.com/speech-api/v2/recognize?output=json&lang=$normalizedLang&client=chromium',
    );

    final response = await http
        .post(
          webSpeechUri,
          headers: const {
            'Content-Type': 'audio/l16; rate=16000;',
          },
          body: wavBytes.sublist(44), // Raw 16kHz linear16 PCM
        )
        .timeout(const Duration(seconds: 20));

    if (response.statusCode != 200) {
      throw Exception('STT endpoint returned HTTP ${response.statusCode} (${webSpeechUri.host})');
    }

    // Response may contain multiple newline-delimited JSON objects
    final lines = response.body.split('\n').where((l) => l.trim().isNotEmpty);
    for (final line in lines) {
      try {
        final obj = jsonDecode(line);
        if (obj is Map<String, dynamic>) {
          final results = obj['result'];
          if (results is List && results.isNotEmpty) {
            final first = results.first;
            if (first is Map<String, dynamic>) {
              final alts = first['alternative'];
              if (alts is List && alts.isNotEmpty) {
                final text = (alts.first as Map<String, dynamic>)['transcript']?.toString() ?? '';
                if (text.trim().isNotEmpty) return text.trim();
              }
            }
          }
        }
      } catch (_) {}
    }
    return '';
  }

  void _setHealth(MicHealthState state, String detail) {
    _health = state;
    _statusDetail = detail;
    _healthController.add(state);
  }

  Future<void> dispose() async {
    cancelRecording();
    await _levelController.close();
    await _healthController.close();
  }
}
