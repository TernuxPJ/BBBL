import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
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

/// Native Windows Win32 FFI game & system-idle detector.
/// Uses `CreateToolhelp32Snapshot` + `Process32FirstW`/`Process32NextW` directly in-process:
/// zero CMD/PowerShell spawns, zero console flash, explicit launcher/overlay exclusion.
class GameDetectorService {
  Timer? _pollTimer;
  String? _currentGame;
  String? get currentGame => _currentGame;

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
  };

  /// Curated 70+ PC game executables mapped to clean display titles.
  static const Map<String, String> knownGames = <String, String>{
    'valorant-win64-shipping.exe': 'Valorant',
    'valorant.exe': 'Valorant',
    'cs2.exe': 'Counter-Strike 2',
    'csgo.exe': 'Counter-Strike',
    'league of legends.exe': 'League of Legends',
    'dota2.exe': 'Dota 2',
    'fortniteclient-win64-shipping.exe': 'Fortnite',
    'r5apex.exe': 'Apex Legends',
    'r5apex_dx12.exe': 'Apex Legends',
    'overwatch.exe': 'Overwatch 2',
    'marvel-win64-shipping.exe': 'Marvel Rivals',
    'rocketleague.exe': 'Rocket League',
    'gta5.exe': 'Grand Theft Auto V',
    'gta5_enhanced.exe': 'GTA V Enhanced',
    'fivem.exe': 'FiveM',
    'fivem_gtaprocess.exe': 'FiveM',
    'rdr2.exe': 'Red Dead Redemption 2',
    'rustclient.exe': 'Rust',
    'eldenring.exe': 'Elden Ring',
    'cyberpunk2077.exe': 'Cyberpunk 2077',
    'witcher3.exe': 'The Witcher 3',
    'bg3.exe': "Baldur's Gate 3",
    'bg3_dx11.exe': "Baldur's Gate 3",
    'robloxplayerbeta.exe': 'Roblox',
    'rainbowsix.exe': 'Rainbow Six Siege',
    'rainbowsix_vulkan.exe': 'Rainbow Six Siege',
    'tslgame.exe': 'PUBG: Battlegrounds',
    'cod.exe': 'Call of Duty',
    'modernwarfare.exe': 'Call of Duty',
    'blackops6.exe': 'Call of Duty: BO6',
    'warzone.exe': 'Call of Duty: Warzone',
    'minecraft.windows.exe': 'Minecraft',
    'genshinimpact.exe': 'Genshin Impact',
    'starrail.exe': 'Honkai: Star Rail',
    'zenlesszonezero.exe': 'Zenless Zone Zero',
    'client-win64-shipping.exe': 'Wuthering Waves',
    'palworld-win64-shipping.exe': 'Palworld',
    'helldivers2.exe': 'Helldivers 2',
    'fc25.exe': 'EA SPORTS FC 25',
    'fc24.exe': 'EA SPORTS FC 24',
    'fifa23.exe': 'FIFA 23',
    'efootball.exe': 'eFootball',
    'deadlock.exe': 'Deadlock',
    'project8.exe': 'Deadlock',
    'hl2.exe': 'Source Engine Game',
    'tf_win64.exe': 'Team Fortress 2',
    'left4dead2.exe': 'Left 4 Dead 2',
    'destiny2.exe': 'Destiny 2',
    'warframe.x64.exe': 'Warframe',
    'escapefromtarkov.exe': 'Escape from Tarkov',
    'pathofexilesteam.exe': 'Path of Exile',
    'pathofexile2steam.exe': 'Path of Exile 2',
    'diablo iv.exe': 'Diablo IV',
    'wow.exe': 'World of Warcraft',
    'wowclassic.exe': 'World of Warcraft Classic',
    'ffxiv_dx11.exe': 'Final Fantasy XIV',
    'lostark.exe': 'Lost Ark',
    'deadbydaylight-win64-shipping.exe': 'Dead by Daylight',
    'phasmophobia.exe': 'Phasmophobia',
    'lethal company.exe': 'Lethal Company',
    'among us.exe': 'Among Us',
    'terraria.exe': 'Terraria',
    'stardew valley.exe': 'Stardew Valley',
    'hollow_knight.exe': 'Hollow Knight',
    'hades.exe': 'Hades',
    'hades2.exe': 'Hades II',
    'factorio.exe': 'Factorio',
    'rimworldwin64.exe': 'RimWorld',
    'civilizationvi.exe': 'Civilization VI',
    'forzahorizon5.exe': 'Forza Horizon 5',
    'assetto_corsa.exe': 'Assetto Corsa',
    'beamng.drive.x64.exe': 'BeamNG.drive',
    'eurotrucks2.exe': 'Euro Truck Simulator 2',
    'dayz_x64.exe': 'DayZ',
    'valheim.exe': 'Valheim',
    'enshrouded.exe': 'Enshrouded',
    'manorlords-win64-shipping.exe': 'Manor Lords',
    'blackmythwukong-win64-shipping.exe': 'Black Myth: Wukong',
    'b1-win64-shipping.exe': 'Black Myth: Wukong',
    'monsterhunterwilds.exe': 'Monster Hunter Wilds',
    'monsterhunterworld.exe': 'Monster Hunter: World',
    'sekiro.exe': 'Sekiro',
    'darksoulsiii.exe': 'Dark Souls III',
    'armoredcore6.exe': 'Armored Core VI',
    'tekken 8.exe': 'Tekken 8',
    'streetfighter6.exe': 'Street Fighter 6',
    'brawlhalla.exe': 'Brawlhalla',
    'osu!.exe': 'osu!',
    'geometrydash.exe': 'Geometry Dash',
    'sims4_x64.exe': 'The Sims 4',
  };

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

  /// Runs a synchronous snapshot scan right now and emits if changed.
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
      if (excludedLaunchers.contains(lower)) continue;

      final match = knownGames[lower];
      if (match != null) return match;

      if (lower == 'javaw.exe' || lower == 'java.exe') {
        hasJava = true;
      }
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
        lii[0] = 8; // sizeof(LASTINPUTINFO)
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

      // PROCESSENTRY32W on 64-bit Windows: total size 568 bytes, szExeFile (WCHAR[260]) at offset 44.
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
