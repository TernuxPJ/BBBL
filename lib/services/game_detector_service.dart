import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/protocol_constants.dart';

// Native Win32 kernel32.dll & user32.dll signatures (zero console window flash).
typedef _CreateToolhelp32SnapshotNative = IntPtr Function(Uint32 dwFlags, Uint32 th32ProcessID);
typedef _CreateToolhelp32SnapshotDart = int Function(int dwFlags, int th32ProcessID);

typedef _Process32FirstWNative = Int32 Function(IntPtr hSnapshot, Pointer<Uint8> lppe);
typedef _Process32FirstWDart = int Function(int hSnapshot, Pointer<Uint8> lppe);

typedef _Process32NextWNative = Int32 Function(IntPtr hSnapshot, Pointer<Uint8> lppe);
typedef _Process32NextWDart = int Function(int hSnapshot, Pointer<Uint8> lppe);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

typedef _GetForegroundWindowNative = IntPtr Function();
typedef _GetForegroundWindowDart = int Function();

typedef _GetWindowTextWNative = Int32 Function(IntPtr hWnd, Pointer<Utf16> lpString, Int32 nMaxCount);
typedef _GetWindowTextWDart = int Function(int hWnd, Pointer<Utf16> lpString, int nMaxCount);

typedef _GetLastInputInfoNative = Int32 Function(Pointer<Uint32> plii);
typedef _GetLastInputInfoDart = int Function(Pointer<Uint32> plii);

typedef _GetTickCountNative = Uint32 Function();
typedef _GetTickCountDart = int Function();

/// Native Windows Win32 FFI game & system-idle detector powered by Discord's
/// Detectable Applications list (`assets/games/detectable_games.json`).
/// Loads built-in bundled games immediately (offline-safe), then refreshes from GitHub repo
/// (or caches locally) with automatic fallback to the built-in database.
class GameDetectorService {
  static const String _kCachedGamesKey = 'bbbl_cached_detectable_games_v1';
  static const String _kGithubGamesUrl =
      'https://raw.githubusercontent.com/oryvexofficial/BBBL/main/assets/games/detectable_games.json';
  static const String _kDiscordDetectableUrl =
      'https://discord.com/api/applications/detectable';

  Timer? _pollTimer;
  String? _currentGame;
  String? get currentGame => _currentGame;

  final Map<String, String> _gameDb = <String, String>{};
  int get loadedGameCount => _gameDb.length;

  String _databaseSource = 'Built-in';
  String get databaseSource => _databaseSource;

  final _gameChangedController = StreamController<String?>.broadcast();
  Stream<String?> get gameChangedStream => _gameChangedController.stream;

  /// Explicit launcher, chat, and overlay executables that must NEVER trigger "In Game".
  static const Set<String> excludedLaunchers = <String>{
    'steam.exe',
    'steamwebhelper.exe',
    'steamservice.exe',
    'epicgameslauncher.exe',
    'epicwebhelper.exe',
    'riotclientservices.exe',
    'riotclientux.exe',
    'riotclientuxrender.exe',
    'battle.net.exe',
    'agent.exe',
    'discord.exe',
    'discordptb.exe',
    'discordcanary.exe',
    'eadesktop.exe',
    'eaapp.exe',
    'eabackgroundservice.exe',
    'ubisoftconnect.exe',
    'upc.exe',
    'goggalaxy.exe',
    'galaxyclient.exe',
    'xboxpcapp.exe',
    'launcher.exe',
    'rockstarservice.exe',
    'socialclubhelper.exe',
    'nvcontainer.exe',
    'obs64.exe',
    'overwolf.exe',
    'curseforge.exe',
    'bbbl.exe',
    'setup.exe',
    'unins000.exe',
    'javaw.exe',
    'java.exe',
  };

  /// Loads built-in `assets/games/detectable_games.json` + local cache, then refreshes from GitHub in background.
  Future<void> initialize() async {
    await _loadBuiltInAsset();
    await _loadCachedGames();
    // Non-blocking background sync from GitHub repo (fallback to built-in if offline)
    unawaited(syncFromRemote());
  }

  Future<void> _loadBuiltInAsset() async {
    try {
      final raw = await rootBundle.loadString('assets/games/detectable_games.json');
      final count = _mergeJsonPayload(raw);
      if (count > 0) {
        _databaseSource = 'Built-in';
      }
    } catch (_) {}
  }

  Future<void> _loadCachedGames() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_kCachedGamesKey);
      if (cached != null && cached.isNotEmpty) {
        final count = _mergeJsonPayload(cached);
        if (count > 0) {
          _databaseSource = 'Cached + Built-in';
        }
      }
    } catch (_) {}
  }

  /// Syncs game database from the BBBL GitHub repo (`assets/games/detectable_games.json`),
  /// with fallback to Discord's detectable endpoint, and gracefully retains Built-in DB if offline.
  Future<bool> syncFromRemote() async {
    try {
      final ghRes = await http
          .get(
            Uri.parse(_kGithubGamesUrl),
            headers: const {'User-Agent': 'BBBL-Desktop/1.0'},
          )
          .timeout(const Duration(seconds: 12));
      if (ghRes.statusCode == 200) {
        final added = _mergeJsonPayload(ghRes.body);
        if (added > 0 || _gameDb.isNotEmpty) {
          _databaseSource = 'GitHub Live';
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_kCachedGamesKey, ghRes.body);
          _scanAndEmit();
          return true;
        }
      }
    } catch (_) {}

    // Secondary fallback: directly query Discord Detectable Applications API
    try {
      final dRes = await http
          .get(
            Uri.parse(_kDiscordDetectableUrl),
            headers: const {'User-Agent': 'BBBL-Desktop/1.0'},
          )
          .timeout(const Duration(seconds: 15));
      if (dRes.statusCode == 200) {
        final decoded = jsonDecode(dRes.body);
        if (decoded is List) {
          final extracted = <String, String>{};
          for (final item in decoded) {
            if (item is! Map<String, dynamic>) continue;
            final name = (item['name'] ?? '').toString().trim();
            final exes = item['executables'];
            if (name.isEmpty || exes is! List) continue;
            for (final exe in exes) {
              if (exe is! Map<String, dynamic>) continue;
              if ((exe['os'] ?? '').toString().toLowerCase() != 'win32') continue;
              final rawName = (exe['name'] ?? '').toString().trim().replaceAll('\\', '/');
              if (rawName.isEmpty) continue;
              final base = rawName.split('/').last.toLowerCase();
              if (!base.endsWith('.exe') || base.length < 5) continue;
              if (excludedLaunchers.contains(base)) continue;
              extracted.putIfAbsent(base, () => name);
            }
          }
          if (extracted.isNotEmpty) {
            _gameDb.addAll(extracted);
            _databaseSource = 'Discord Live';
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_kCachedGamesKey, jsonEncode({'games': _gameDb}));
            _scanAndEmit();
            return true;
          }
        }
      }
    } catch (_) {}

    return false;
  }

  int _mergeJsonPayload(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic> && decoded['games'] is Map<String, dynamic>) {
        final map = decoded['games'] as Map<String, dynamic>;
        var count = 0;
        map.forEach((k, v) {
          final exe = k.trim().toLowerCase();
          final title = v.toString().trim();
          if (exe.endsWith('.exe') &&
              title.isNotEmpty &&
              !excludedLaunchers.contains(exe)) {
            _gameDb[exe] = title;
            count++;
          }
        });
        return count;
      }
    } catch (_) {}
    return 0;
  }

  /// Starts instant startup detection + periodic polling.
  void start() {
    stop();
    _scanAndEmit();
    _pollTimer = Timer.periodic(BbblConstants.gamePollInterval, (_) => _scanAndEmit());
  }

  void stop() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  String? scanNow() {
    _scanAndEmit();
    return _currentGame;
  }

  void _scanAndEmit() {
    final detected = detectRunningGame();
    if (detected != _currentGame) {
      _currentGame = detected;
      _gameChangedController.add(detected);
    }
  }

  /// Enumerates running Windows processes natively via Toolhelp32 API.
  String? detectRunningGame() {
    if (!Platform.isWindows) return null;

    final processes = _enumerateProcessNames();
    if (processes.isEmpty) return null;

    bool hasJava = false;
    for (final exe in processes) {
      final lower = exe.toLowerCase();
      if (lower == 'javaw.exe' || lower == 'java.exe') {
        hasJava = true;
        continue;
      }
      if (excludedLaunchers.contains(lower)) continue;

      final match = _gameDb[lower];
      if (match != null) return match;
    }

    // Disambiguate Minecraft Java / Lunar / Feather / Badlion via active window title
    if (hasJava) {
      final fgTitle = _getForegroundWindowTitle().toLowerCase();
      if (fgTitle.contains('minecraft') ||
          fgTitle.contains('lunar client') ||
          fgTitle.contains('feather client') ||
          fgTitle.contains('badlion')) {
        return 'Minecraft';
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
      final getLastInputInfo = user32.lookupFunction<_GetLastInputInfoNative, _GetLastInputInfoDart>(
        'GetLastInputInfo',
      );
      final getTickCount = kernel32.lookupFunction<_GetTickCountNative, _GetTickCountDart>(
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

  List<String> _enumerateProcessNames() {
    final result = <String>[];
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final createSnapshot = kernel32.lookupFunction<
          _CreateToolhelp32SnapshotNative, _CreateToolhelp32SnapshotDart>(
        'CreateToolhelp32Snapshot',
      );
      final process32FirstW =
          kernel32.lookupFunction<_Process32FirstWNative, _Process32FirstWDart>(
        'Process32FirstW',
      );
      final process32NextW =
          kernel32.lookupFunction<_Process32NextWNative, _Process32NextWDart>(
        'Process32NextW',
      );
      final closeHandle =
          kernel32.lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

      const th32csSnapProcess = 0x00000002;
      final hSnapshot = createSnapshot(th32csSnapProcess, 0);
      if (hSnapshot == 0 || hSnapshot == -1) return result;

      const entrySize = 568;
      const exeNameOffset = 44;
      final entryPtr = calloc<Uint8>(entrySize);
      try {
        entryPtr.cast<Uint32>().value = entrySize;
        if (process32FirstW(hSnapshot, entryPtr) != 0) {
          do {
            final namePtr = Pointer<Utf16>.fromAddress(entryPtr.address + exeNameOffset);
            final exeName = namePtr.toDartString();
            if (exeName.isNotEmpty) result.add(exeName);
          } while (process32NextW(hSnapshot, entryPtr) != 0);
        }
      } finally {
        calloc.free(entryPtr);
        closeHandle(hSnapshot);
      }
    } catch (_) {}
    return result;
  }

  String _getForegroundWindowTitle() {
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final getFg =
          user32.lookupFunction<_GetForegroundWindowNative, _GetForegroundWindowDart>(
        'GetForegroundWindow',
      );
      final getText = user32.lookupFunction<_GetWindowTextWNative, _GetWindowTextWDart>(
        'GetWindowTextW',
      );
      final hWnd = getFg();
      if (hWnd == 0) return '';
      final buf = calloc<Uint16>(256).cast<Utf16>();
      try {
        final len = getText(hWnd, buf, 256);
        return len > 0 ? buf.toDartString(length: len) : '';
      } finally {
        calloc.free(buf);
      }
    } catch (_) {
      return '';
    }
  }

  Future<void> dispose() async {
    stop();
    await _gameChangedController.close();
  }
}
