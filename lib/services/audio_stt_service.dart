import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:path_provider/path_provider.dart';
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

typedef _KeybdEventNative = Void Function(
  Uint8 bVk,
  Uint8 bScan,
  Uint32 dwFlags,
  IntPtr dwExtraInfo,
);
typedef _KeybdEventDart = void Function(
  int bVk,
  int bScan,
  int dwFlags,
  int dwExtraInfo,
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
/// and reliable 2-tier Speech-to-Text engine:
/// 1) Groq / OpenAI Whisper (`whisper-large-v3-turbo`) when an API key is configured (flawless EN + FA).
/// 2) Windows Native Offline `System.Speech` recognizer when no API key is configured (zero HTTP 400).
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

  /// Triggers Windows 10/11 built-in 100% FREE Microsoft Neural Voice Typing (Win + H)
  /// directly into the currently focused text box — supports both English and Persian (fa-IR) with zero API keys.
  void launchWindowsVoiceTyping() {
    if (!Platform.isWindows) return;
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final keybdEvent =
          user32.lookupFunction<_KeybdEventNative, _KeybdEventDart>('keybd_event');
      const vkLwin = 0x5B;
      const vkH = 0x48;
      const keyeventfKeyup = 0x0002;
      keybdEvent(vkLwin, 0, 0, 0);
      keybdEvent(vkH, 0, 0, 0);
      keybdEvent(vkH, 0, keyeventfKeyup, 0);
      keybdEvent(vkLwin, 0, keyeventfKeyup, 0);
    } catch (_) {}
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

      final wfx = calloc<Uint8>(18);
      final wfxView = wfx.asTypedList(18).buffer.asByteData();
      wfxView.setUint16(0, 1, Endian.little);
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

      const hdrSize = 48;
      for (var i = 0; i < _bufferCount; i++) {
        final buf = calloc<Uint8>(_chunkBytes);
        final hdr = calloc<Uint8>(hdrSize);
        final hdrData = hdr.asTypedList(hdrSize).buffer.asByteData();
        hdrData.setUint64(0, buf.address, Endian.little);
        hdrData.setUint32(8, _chunkBytes, Endian.little);
        hdrData.setUint32(12, 0, Endian.little);
        hdrData.setUint32(24, 0, Endian.little);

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

  /// Stops recording and transcribes audio via Whisper (if API key provided) or Windows Native Offline STT.
  Future<SttResult> stopAndTranscribe({
    required String languageCode,
    String apiKey = '',
  }) async {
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
        errorMessage: 'Audio was too short. Speak for at least 1 second.',
      );
    }

    _setHealth(MicHealthState.transcribing, 'Transcribing ($languageCode)...');
    final wavBytes = _wrapPcmAsWav(pcmBytes);

    try {
      final trimmedKey = apiKey.trim();
      String transcript;
      if (trimmedKey.isNotEmpty) {
        transcript = await _transcribeWithWhisper(wavBytes, languageCode, trimmedKey);
      } else {
        if (languageCode == 'fa-IR') {
          _setHealth(MicHealthState.ready, 'Ready');
          return const SttResult(
            success: false,
            transcript: '',
            errorMessage:
                'Windows Voice Typing (Win+H) opened for free Persian/English dictation! (Or add a free Groq key in Settings for one-tap voice status).',
          );
        }
        transcript = await _transcribeWithWindowsOffline(wavBytes);
      }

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

  Uint8List _wrapPcmAsWav(Uint8List pcm) {
    final header = ByteData(44);
    final dataSize = pcm.length;
    final byteRate = _sampleRate * _channels * _bytesPerSample;

    header.setUint32(0, 0x52494646, Endian.big);
    header.setUint32(4, 36 + dataSize, Endian.little);
    header.setUint32(8, 0x57415645, Endian.big);
    header.setUint32(12, 0x666D7420, Endian.big);
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, _channels, Endian.little);
    header.setUint32(24, _sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, _channels * _bytesPerSample, Endian.little);
    header.setUint16(34, _bitsPerSample, Endian.little);
    header.setUint32(36, 0x64617461, Endian.big);
    header.setUint32(40, dataSize, Endian.little);

    final out = Uint8List(44 + dataSize);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataSize, pcm);
    return out;
  }

  /// Transcribes WAV audio using Groq (`gsk_...`, whisper-large-v3-turbo) or OpenAI Whisper (`sk-...`).
  Future<String> _transcribeWithWhisper(
    Uint8List wavBytes,
    String lang,
    String apiKey,
  ) async {
    final isGroq = apiKey.startsWith('gsk_');
    final endpoint = isGroq
        ? Uri.parse('https://api.groq.com/openai/v1/audio/transcriptions')
        : Uri.parse('https://api.openai.com/v1/audio/transcriptions');
    final model = isGroq ? 'whisper-large-v3-turbo' : 'whisper-1';
    final isoLang = lang == 'fa-IR' ? 'fa' : 'en';

    final req = http.MultipartRequest('POST', endpoint);
    req.headers['Authorization'] = 'Bearer $apiKey';
    req.fields['model'] = model;
    req.fields['language'] = isoLang;
    req.fields['response_format'] = 'json';
    req.files.add(
      http.MultipartFile.fromBytes(
        'file',
        wavBytes,
        filename: 'bbbl_voice.wav',
        contentType: MediaType('audio', 'wav'),
      ),
    );

    final streamed = await req.send().timeout(const Duration(seconds: 25));
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Whisper API HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body);
    if (decoded is Map<String, dynamic> && decoded['text'] != null) {
      return decoded['text'].toString().trim();
    }
    return '';
  }

  /// Offline zero-key Windows Speech Recognition via built-in `System.Speech` on the temp WAV file.
  Future<String> _transcribeWithWindowsOffline(Uint8List wavBytes) async {
    if (!Platform.isWindows) return '';
    final tmpDir = await getTemporaryDirectory();
    final wavFile = File('${tmpDir.path}\\bbbl_stt_${DateTime.now().millisecondsSinceEpoch}.wav');
    await wavFile.writeAsBytes(wavBytes, flush: true);

    try {
      final safePath = wavFile.path.replaceAll("'", "''");
      final psScript = '''
Add-Type -AssemblyName System.Speech
\$r = New-Object System.Speech.Recognition.SpeechRecognitionEngine
\$r.LoadGrammar((New-Object System.Speech.Recognition.DictationGrammar))
\$r.SetInputToWaveFile('$safePath')
\$out = @()
while (\$true) {
  \$res = \$r.Recognize()
  if (\$null -eq \$res) { break }
  if (\$res.Text) { \$out += \$res.Text }
}
\$r.Dispose()
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output (\$out -join ' ')
''';
      final encoded = base64Encode(utf8.encode(psScript));
      // Use UTF-16LE encoding required by powershell -EncodedCommand
      final utf16Bytes = BytesBuilder();
      for (final codeUnit in psScript.codeUnits) {
        utf16Bytes.addByte(codeUnit & 0xFF);
        utf16Bytes.addByte((codeUnit >> 8) & 0xFF);
      }
      final encodedUtf16 = base64Encode(utf16Bytes.toBytes());
      assert(encoded.isNotEmpty);

      final proc = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-EncodedCommand',
          encodedUtf16,
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 20));

      if (proc.exitCode == 0) {
        return proc.stdout.toString().trim();
      }
      return '';
    } finally {
      try {
        if (await wavFile.exists()) await wavFile.delete();
      } catch (_) {}
    }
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
