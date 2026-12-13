import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/protocol_constants.dart';

// Native Win32 user32.dll & kernel32.dll signatures for visible-window process detection.
typedef _EnumWindowsProcNative = Int32 Function(IntPtr hWnd, IntPtr lParam);
typedef _EnumWindowsNative = Int32 Function(
  Pointer<NativeFunction<_EnumWindowsProcNative>> lpEnumFunc,
  IntPtr lParam,
);
typedef _EnumWindowsDart = int Function(
  Pointer<NativeFunction<_EnumWindowsProcNative>> lpEnumFunc,
  int lParam,
);

typedef _IsWindowVisibleNative = Int32 Function(IntPtr hWnd);
typedef _IsWindowVisibleDart = int Function(int hWnd);

typedef _GetWindowTextLengthWNative = Int32 Function(IntPtr hWnd);
typedef _GetWindowTextLengthWDart = int Function(int hWnd);

typedef _GetWindowTextWNative = Int32 Function(
  IntPtr hWnd,
  Pointer<Utf16> lpString,
  Int32 nMaxCount,
);
typedef _GetWindowTextWDart = int Function(
  int hWnd,
  Pointer<Utf16> lpString,
  int nMaxCount,
);

typedef _GetWindowThreadProcessIdNative = Uint32 Function(
  IntPtr hWnd,
  Pointer<Uint32> lpdwProcessId,
);
typedef _GetWindowThreadProcessIdDart = int Function(
  int hWnd,
  Pointer<Uint32> lpdwProcessId,
);

typedef _GetForegroundWindowNative = IntPtr Function();
typedef _GetForegroundWindowDart = int Function();

typedef _OpenProcessNative = IntPtr Function(
  Uint32 dwDesiredAccess,
  Int32 bInheritHandle,
  Uint32 dwProcessId,
);
typedef _OpenProcessDart = int Function(
  int dwDesiredAccess,
  int bInheritHandle,
  int dwProcessId,
);

typedef _QueryFullProcessImageNameWNative = Int32 Function(
  IntPtr hProcess,
  Uint32 dwFlags,
  Pointer<Utf16> lpExeName,
  Pointer<Uint32> lpdwSize,
);
typedef _QueryFullProcessImageNameWDart = int Function(
  int hProcess,
  int dwFlags,
  Pointer<Utf16> lpExeName,
  Pointer<Uint32> lpdwSize,
);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

typedef _GetLastInputInfoNative = Int32 Function(Pointer<Uint32> plii);
typedef _GetLastInputInfoDart = int Function(Pointer<Uint32> plii);

typedef _GetTickCountNative = Uint32 Function();
typedef _GetTickCountDart = int Function();

const int _kProcessQueryLimitedInformation = 0x1000;

// Isolate-local collector used by synchronous Win32 EnumWindows callback.
final List<int> _isolateCollectedHwnds = <int>[];
int _isolateEnumWindowsCallback(int hWnd, int lParam) {
  _isolateCollectedHwnds.add(hWnd);
  return 1;
}

class _VisibleWindowInfo {
  const _VisibleWindowInfo({
    required this.pid,
    required this.title,
    required this.exeName,
    required this.fullPath,
    required this.isForeground,
  });

  final int pid;
  final String title;
  final String exeName;
  final String fullPath;
  final bool isForeground;
}

/// Top-level function that runs Win32 visible-window enumeration inside a
/// background Dart Isolate so it never blocks the Flutter UI thread.
List<_VisibleWindowInfo> _enumerateVisibleWindowsInIsolate() {
  final result = <_VisibleWindowInfo>[];
  if (!Platform.isWindows) return result;
  try {
    final user32 = DynamicLibrary.open('user32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');

    final enumWindows = user32
        .lookupFunction<_EnumWindowsNative, _EnumWindowsDart>('EnumWindows');
    final isWindowVisible = user32
        .lookupFunction<_IsWindowVisibleNative, _IsWindowVisibleDart>(
      'IsWindowVisible',
    );
    final getWindowTextLen = user32.lookupFunction<_GetWindowTextLengthWNative,
        _GetWindowTextLengthWDart>('GetWindowTextLengthW');
    final getWindowText = user32
        .lookupFunction<_GetWindowTextWNative, _GetWindowTextWDart>(
      'GetWindowTextW',
    );
    final getWindowPid = user32.lookupFunction<_GetWindowThreadProcessIdNative,
        _GetWindowThreadProcessIdDart>('GetWindowThreadProcessId');
    final getForeground = user32.lookupFunction<_GetForegroundWindowNative,
        _GetForegroundWindowDart>('GetForegroundWindow');
    final openProcess = kernel32
        .lookupFunction<_OpenProcessNative, _OpenProcessDart>('OpenProcess');
    final queryImageName = kernel32.lookupFunction<
        _QueryFullProcessImageNameWNative,
        _QueryFullProcessImageNameWDart>('QueryFullProcessImageNameW');
    final closeHandle = kernel32
        .lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

    final fgHwnd = getForeground();
    _isolateCollectedHwnds.clear();
    final cbPtr = Pointer.fromFunction<_EnumWindowsProcNative>(
      _isolateEnumWindowsCallback,
      0,
    );
    enumWindows(cbPtr, 0);

    final pidPtr = calloc<Uint32>();
    final titleBuf = calloc<Uint16>(256).cast<Utf16>();
    final pathBuf = calloc<Uint16>(1024).cast<Utf16>();
    final sizePtr = calloc<Uint32>();
    final seenPids = <int>{};

    try {
      for (final hWnd in _isolateCollectedHwnds) {
        if (isWindowVisible(hWnd) == 0) continue;
        final titleLen = getWindowTextLen(hWnd);
        if (titleLen <= 0) continue;

        pidPtr.value = 0;
        getWindowPid(hWnd, pidPtr);
        final pid = pidPtr.value;
        if (pid == 0 || seenPids.contains(pid)) continue;

        final actualTitleLen = getWindowText(hWnd, titleBuf, 256);
        final title = actualTitleLen > 0
            ? titleBuf.toDartString(length: actualTitleLen)
            : '';
        if (title.trim().isEmpty) continue;

        final hProc = openProcess(_kProcessQueryLimitedInformation, 0, pid);
        if (hProc == 0) continue;
        try {
          sizePtr.value = 1024;
          if (queryImageName(hProc, 0, pathBuf, sizePtr) != 0) {
            final fullPath = pathBuf.toDartString(length: sizePtr.value);
            final normalized = fullPath.replaceAll('/', '\\');
            final exeName = normalized.split('\\').last;
            if (exeName.isNotEmpty) {
              seenPids.add(pid);
              result.add(
                _VisibleWindowInfo(
                  pid: pid,
                  title: title,
                  exeName: exeName,
                  fullPath: normalized,
                  isForeground: hWnd == fgHwnd,
                ),
              );
            }
          }
        } finally {
          closeHandle(hProc);
        }
      }
    } finally {
      calloc.free(pidPtr);
      calloc.free(titleBuf);
      calloc.free(pathBuf);
      calloc.free(sizePtr);
    }
  } catch (_) {}
  return result;
}

/// Top-level JSON parser for `detectable_games.json` run off the UI thread.
Map<String, String> _parseGamesJsonIsolate(String rawJson) {
  final out = <String, String>{};
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is Map<String, dynamic> &&
        decoded['games'] is Map<String, dynamic>) {
      final map = decoded['games'] as Map<String, dynamic>;
      map.forEach((k, v) {
        final exe = k.trim().toLowerCase();
        final title = v.toString().trim();
        if (exe.endsWith('.exe') &&
            exe.length >= 6 &&
            title.isNotEmpty &&
            !GameDetectorService.excludedLaunchers.contains(exe)) {
          out[exe] = title;
        }
      });
    }
  } catch (_) {}
  return out;
}

/// Top-level JSON parser for Discord's detectable applications list run off-thread.
Map<String, String> _parseDiscordDetectableIsolate(String rawJson) {
  final extracted = <String, String>{};
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is List) {
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final name = (item['name'] ?? '').toString().trim();
        final exes = item['executables'];
        if (name.isEmpty || exes is! List) continue;
        for (final exe in exes) {
          if (exe is! Map<String, dynamic>) continue;
          if ((exe['os'] ?? '').toString().toLowerCase() != 'win32') continue;
          if (exe['is_launcher'] == true) continue;
          final rawName =
              (exe['name'] ?? '').toString().trim().replaceAll('\\', '/');
          if (rawName.isEmpty) continue;
          final base = rawName.split('/').last.toLowerCase();
          if (!base.endsWith('.exe') || base.length < 6) continue;
          if (GameDetectorService.excludedLaunchers.contains(base)) continue;
          extracted.putIfAbsent(base, () => name);
        }
      }
    }
  } catch (_) {}
  return extracted;
}

/// Native Windows Win32 FFI game & system-idle detector powered by Discord's
/// Detectable Applications list (`assets/games/detectable_games.json`).
///
/// Runs all Win32 `EnumWindows` process scanning and JSON parsing inside background
/// Dart Isolates so the UI thread stays at a locked full FPS, and automatically
/// throttles polling when BBBL is minimized to the system tray.
class GameDetectorService {
  static const String _kCachedGamesKey = 'bbbl_cached_detectable_games_v2';
  static const String _kGithubGamesUrl =
      'https://raw.githubusercontent.com/oryvexofficial/BBBL/main/assets/games/detectable_games.json';
  static const String _kDiscordDetectableUrl =
      'https://discord.com/api/applications/detectable';

  Timer? _pollTimer;
  bool _isRunning = false;
  bool _inBackgroundMode = false;
  bool _scanInFlight = false;
  bool _disposed = false;

  String? _currentGame;
  String? get currentGame => _currentGame;

  final Map<String, String> _gameDb = <String, String>{};
  int get loadedGameCount => _gameDb.length;

  String _databaseSource = 'Built-in';
  String get databaseSource => _databaseSource;

  final _gameChangedController = StreamController<String?>.broadcast();
  Stream<String?> get gameChangedStream => _gameChangedController.stream;

  static const Set<String> excludedGameNames = <String>{
    'last man standing',
  };

  static const Set<String> excludedLaunchers = <String>{
    'lms.exe',
    'jhi_service.exe',
    'igfxem.exe',
    'igfxtray.exe',
    'svchost.exe',
    'explorer.exe',
    'dwm.exe',
    'taskmgr.exe',
    'searchhost.exe',
    'shellexperiencehost.exe',
    'startmenuexperiencehost.exe',
    'applicationframehost.exe',
    'systemsettings.exe',
    'cmd.exe',
    'powershell.exe',
    'pwsh.exe',
    'windowsterminal.exe',
    'conhost.exe',
    'notepad.exe',
    'mspaint.exe',
    'calc.exe',
    'game.exe',
    'client.exe',
    'app.exe',
    'main.exe',
    'start.exe',
    'run.exe',
    'play.exe',
    'bin.exe',
    'host.exe',
    'service.exe',
    'helper.exe',
    'updater.exe',
    'update.exe',
    'setup.exe',
    'install.exe',
    'uninstall.exe',
    'unins000.exe',
    'launcher.exe',
    'bootstrap.exe',
    'server.exe',
    'proxy.exe',
    'agent.exe',
    'steam.exe',
    'steamwebhelper.exe',
    'steamservice.exe',
    'epicgameslauncher.exe',
    'epicwebhelper.exe',
    'riotclientservices.exe',
    'riotclientux.exe',
    'riotclientuxrender.exe',
    'battle.net.exe',
    'eadesktop.exe',
    'eaapp.exe',
    'eabackgroundservice.exe',
    'ubisoftconnect.exe',
    'upc.exe',
    'goggalaxy.exe',
    'galaxyclient.exe',
    'xboxpcapp.exe',
    'rockstarservice.exe',
    'socialclubhelper.exe',
    'curseforge.exe',
    'overwolf.exe',
    'nvcontainer.exe',
    'nvidia overlay.exe',
    'chrome.exe',
    'msedge.exe',
    'firefox.exe',
    'brave.exe',
    'opera.exe',
    'vivaldi.exe',
    'discord.exe',
    'discordptb.exe',
    'discordcanary.exe',
    'telegram.exe',
    'whatsapp.exe',
    'slack.exe',
    'teams.exe',
    'spotify.exe',
    'vlc.exe',
    'obs64.exe',
    'obs32.exe',
    'code.exe',
    'devenv.exe',
    'idea64.exe',
    'androidstudio64.exe',
    'python.exe',
    'pythonw.exe',
    'node.exe',
    'javaw.exe',
    'java.exe',
    'bbbl.exe',
    'oryvexvpn.exe',
    'xray.exe',
    'sing-box.exe',
  };

  static const List<String> _excludedPathSubstrings = <String>[
    r'\windows\system32\',
    r'\windows\syswow64\',
    r'\windows\immersivecontrolpanel\',
    r'\intel\icls',
    r'\intel\intel(r) management engine',
    r'\nvidia corporation\nvcontainer',
    r'\windowsapps\microsoft.',
  ];

  Future<void> initialize() async {
    await _loadBuiltInAsset();
    await _loadCachedGames();
    unawaited(syncFromRemote());
  }

  Future<void> _loadBuiltInAsset() async {
    try {
      final raw =
          await rootBundle.loadString('assets/games/detectable_games.json');
      final parsed = await compute(_parseGamesJsonIsolate, raw);
      if (parsed.isNotEmpty) {
        _gameDb.addAll(parsed);
        _databaseSource = 'Built-in';
      }
    } catch (_) {}
  }

  Future<void> _loadCachedGames() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_kCachedGamesKey);
      if (cached != null && cached.isNotEmpty) {
        final parsed = await compute(_parseGamesJsonIsolate, cached);
        if (parsed.isNotEmpty) {
          _gameDb.addAll(parsed);
          _databaseSource = 'Cached + Built-in';
        }
      }
    } catch (_) {}
  }

  Future<bool> syncFromRemote() async {
    try {
      final ghRes = await http
          .get(
            Uri.parse(_kGithubGamesUrl),
            headers: const {'User-Agent': 'BBBL-Desktop/2.0'},
          )
          .timeout(const Duration(seconds: 12));
      if (ghRes.statusCode == 200) {
        final parsed = await compute(_parseGamesJsonIsolate, ghRes.body);
        if (parsed.isNotEmpty || _gameDb.isNotEmpty) {
          _gameDb.addAll(parsed);
          _databaseSource = 'GitHub Live';
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_kCachedGamesKey, ghRes.body);
          unawaited(_scanAndEmitAsync());
          return true;
        }
      }
    } catch (_) {}

    try {
      final dRes = await http
          .get(
            Uri.parse(_kDiscordDetectableUrl),
            headers: const {'User-Agent': 'BBBL-Desktop/2.0'},
          )
          .timeout(const Duration(seconds: 15));
      if (dRes.statusCode == 200) {
        final extracted =
            await compute(_parseDiscordDetectableIsolate, dRes.body);
        if (extracted.isNotEmpty) {
          _gameDb.addAll(extracted);
          _databaseSource = 'Discord Live';
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            _kCachedGamesKey,
            jsonEncode({'games': _gameDb}),
          );
          unawaited(_scanAndEmitAsync());
          return true;
        }
      }
    } catch (_) {}

    return false;
  }

  void start() {
    _isRunning = true;
    _restartTimer();
    unawaited(_scanAndEmitAsync());
  }

  void stop() {
    _isRunning = false;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Throttles polling frequency when BBBL is minimized to tray to keep idle CPU near 0%.
  void setBackgroundMode(bool inTray) {
    if (_inBackgroundMode == inTray) return;
    _inBackgroundMode = inTray;
    if (_isRunning) {
      _restartTimer();
    }
  }

  void _restartTimer() {
    _pollTimer?.cancel();
    final interval = _inBackgroundMode
        ? BbblConstants.gamePollIdleInterval
        : BbblConstants.gamePollInterval;
    _pollTimer = Timer.periodic(interval, (_) {
      unawaited(_scanAndEmitAsync());
    });
  }

  Future<String?> scanNowAsync() async {
    await _scanAndEmitAsync();
    return _currentGame;
  }

  String? scanNow() {
    unawaited(_scanAndEmitAsync());
    return _currentGame;
  }

  Future<void> _scanAndEmitAsync() async {
    if (_scanInFlight || _disposed || !Platform.isWindows) return;
    _scanInFlight = true;
    try {
      final windows = await Isolate.run(_enumerateVisibleWindowsInIsolate);
      if (_disposed) return;
      final detected = _matchGameFromWindows(windows);
      if (detected != _currentGame) {
        _currentGame = detected;
        if (!_gameChangedController.isClosed) {
          _gameChangedController.add(detected);
        }
      }
    } catch (_) {
    } finally {
      _scanInFlight = false;
    }
  }

  String? _matchGameFromWindows(List<_VisibleWindowInfo> windows) {
    if (windows.isEmpty) return null;
    final sorted = List<_VisibleWindowInfo>.from(windows)
      ..sort(
        (a, b) => (b.isForeground ? 1 : 0).compareTo(a.isForeground ? 1 : 0),
      );

    for (final w in sorted) {
      final exe = w.exeName.toLowerCase();
      final lowerPath = w.fullPath.toLowerCase();
      final lowerTitle = w.title.toLowerCase();

      if (_excludedPathSubstrings.any(lowerPath.contains)) continue;

      if (exe == 'javaw.exe' || exe == 'java.exe') {
        if (lowerTitle.contains('minecraft') ||
            lowerTitle.contains('lunar client') ||
            lowerTitle.contains('feather client') ||
            lowerTitle.contains('badlion')) {
          return 'Minecraft';
        }
        continue;
      }

      if (excludedLaunchers.contains(exe)) continue;

      final match = _gameDb[exe];
      if (match != null && !excludedGameNames.contains(match.toLowerCase())) {
        return match;
      }
    }
    return null;
  }

  /// Returns system idle duration in seconds via Win32 `GetLastInputInfo`.
  int getSystemIdleSeconds() {
    if (!Platform.isWindows) return 0;
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final getLastInputInfo = user32
          .lookupFunction<_GetLastInputInfoNative, _GetLastInputInfoDart>(
        'GetLastInputInfo',
      );
      final getTickCount = kernel32
          .lookupFunction<_GetTickCountNative, _GetTickCountDart>(
        'GetTickCount',
      );

      final lii = calloc<Uint32>(2);
      try {
        lii[0] = 8;
        if (getLastInputInfo(lii) != 0) {
          final nowTicks = getTickCount();
          final lastTicks = lii[1];
          final diffMs = (nowTicks - lastTicks) & 0xFFFFFFFF;
          return diffMs ~/ 1000;
        }
      } finally {
        calloc.free(lii);
      }
    } catch (_) {}
    return 0;
  }

  Future<void> dispose() async {
    _disposed = true;
    stop();
    await _gameChangedController.close();
  }
}
