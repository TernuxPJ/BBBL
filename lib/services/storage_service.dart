import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../core/constants/protocol_constants.dart';
import '../core/models/app_settings.dart';
import '../core/models/proxy_config.dart';

/// Persists BBBL user profile, relay configuration, microphone selection, proxy settings, and preferences.
class StorageService {
  static const String _kUserId = 'bbbl_user_id';
  static const String _kDisplayName = 'bbbl_display_name';
  static const String _kRoomCode = 'bbbl_room_code';
  static const String _kRelayUrl = 'bbbl_relay_url';
  static const String _kAvatarData = 'bbbl_avatar_data';
  static const String _kWorkerName = 'bbbl_cf_worker_name';
  static const String _kMicDeviceId = 'bbbl_mic_device_id';
  static const String _kMicName = 'bbbl_mic_device_name';
  static const String _kAutoGame = 'bbbl_auto_game_detect';
  static const String _kAutoIdle = 'bbbl_auto_idle_enabled';
  static const String _kAutoIdleMins = 'bbbl_auto_idle_minutes';
  static const String _kNotifications = 'bbbl_notifications_enabled_v3';
  static const String _kSavedCfToken = 'bbbl_cf_api_token_v1';
  static const String _kSoundEffects = 'bbbl_sound_effects_enabled';
  static const String _kCloseActionPref = 'bbbl_close_action_pref_v1';
  static const String _kProxySettings = 'bbbl_proxy_settings_v1';
  static const String _kHiddenMessageIds = 'bbbl_hidden_message_ids_v1';
  static const String _kPendingDeleteIds = 'bbbl_pending_delete_ids_v1';

  Future<AppSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    var userId = prefs.getString(_kUserId);
    if (userId == null || userId.trim().isEmpty) {
      userId = const Uuid().v4();
      await prefs.setString(_kUserId, userId);
    }

    final closePref = prefs.getString(_kCloseActionPref) ?? 'ask';
    final normalizedClosePref =
        (closePref == 'tray' || closePref == 'quit') ? closePref : 'ask';

    return AppSettings(
      userId: userId,
      displayName: prefs.getString(_kDisplayName) ?? 'Player',
      roomCode: prefs.getString(_kRoomCode) ?? BbblConstants.defaultRoomCode,
      relayUrl: prefs.getString(_kRelayUrl) ?? '',
      avatarData: prefs.getString(_kAvatarData),
      cloudflareWorkerName:
          prefs.getString(_kWorkerName) ?? BbblConstants.defaultWorkerName,
      savedCloudflareToken: prefs.getString(_kSavedCfToken) ?? '',
      selectedMicDeviceId: prefs.getInt(_kMicDeviceId) ?? -1,
      selectedMicName:
          prefs.getString(_kMicName) ?? 'System Default Microphone',
      autoGameDetect: prefs.getBool(_kAutoGame) ?? true,
      autoIdleEnabled: prefs.getBool(_kAutoIdle) ?? true,
      autoIdleMinutes: prefs.getInt(_kAutoIdleMins) ?? 10,
      notificationsEnabled: prefs.getBool(_kNotifications) ?? true,
      soundEffectsEnabled: prefs.getBool(_kSoundEffects) ?? true,
      closeActionPreference: normalizedClosePref,
      proxySettings:
          ProxySettings.fromJsonString(prefs.getString(_kProxySettings)),
    );
  }

  Future<void> saveSettings(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUserId, settings.userId);
    await prefs.setString(_kDisplayName, settings.displayName);
    await prefs.setString(_kRoomCode, settings.roomCode.trim().toUpperCase());
    await prefs.setString(_kRelayUrl, settings.relayUrl.trim());
    if (settings.avatarData != null && settings.avatarData!.isNotEmpty) {
      await prefs.setString(_kAvatarData, settings.avatarData!);
    } else {
      await prefs.remove(_kAvatarData);
    }
    await prefs.setString(_kWorkerName, settings.cloudflareWorkerName.trim());
    if (settings.savedCloudflareToken.trim().isNotEmpty) {
      await prefs.setString(
        _kSavedCfToken,
        settings.savedCloudflareToken.trim(),
      );
    } else {
      await prefs.remove(_kSavedCfToken);
    }
    await prefs.setInt(_kMicDeviceId, settings.selectedMicDeviceId);
    await prefs.setString(_kMicName, settings.selectedMicName);
    await prefs.setBool(_kAutoGame, settings.autoGameDetect);
    await prefs.setBool(_kAutoIdle, settings.autoIdleEnabled);
    await prefs.setInt(_kAutoIdleMins, settings.autoIdleMinutes);
    await prefs.setBool(_kNotifications, settings.notificationsEnabled);
    await prefs.setBool(_kSoundEffects, settings.soundEffectsEnabled);
    await prefs.setString(_kCloseActionPref, settings.closeActionPreference);
    await prefs.setString(
      _kProxySettings,
      settings.proxySettings.toJsonString(),
    );
  }

  Future<Set<String>> loadHiddenMessageIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_kHiddenMessageIds) ?? const <String>[])
        .toSet();
  }

  Future<void> saveHiddenMessageIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final list = ids.length > 2000
        ? ids.toList().sublist(ids.length - 2000)
        : ids.toList();
    await prefs.setStringList(_kHiddenMessageIds, list);
  }

  Future<Set<String>> loadPendingDeleteIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_kPendingDeleteIds) ?? const <String>[])
        .toSet();
  }

  Future<void> savePendingDeleteIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final list = ids.length > 500
        ? ids.toList().sublist(ids.length - 500)
        : ids.toList();
    await prefs.setStringList(_kPendingDeleteIds, list);
  }
}
