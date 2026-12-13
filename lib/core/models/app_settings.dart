import '../constants/protocol_constants.dart';
import 'proxy_config.dart';

/// Persisted user configuration for BBBL.
class AppSettings {
  const AppSettings({
    required this.userId,
    required this.displayName,
    required this.roomCode,
    required this.relayUrl,
    this.avatarData,
    this.cloudflareWorkerName = BbblConstants.defaultWorkerName,
    this.savedCloudflareToken = '',
    this.selectedMicDeviceId = -1,
    this.selectedMicName = 'System Default Microphone',
    this.autoGameDetect = true,
    this.autoIdleEnabled = true,
    this.autoIdleMinutes = 10,
    this.notificationsEnabled = true,
    this.soundEffectsEnabled = true,
    this.closeActionPreference = 'ask',
    this.proxySettings = const ProxySettings(),
  });

  final String userId;
  final String displayName;
  final String roomCode;
  final String relayUrl;
  final String? avatarData;
  final String cloudflareWorkerName;
  final String savedCloudflareToken;
  final int selectedMicDeviceId;
  final String selectedMicName;
  final bool autoGameDetect;
  final bool autoIdleEnabled;
  final int autoIdleMinutes;
  final bool notificationsEnabled;
  final bool soundEffectsEnabled;
  /// Behavior when clicking the window close button: `'ask'`, `'tray'`, or `'quit'`.
  final String closeActionPreference;
  final ProxySettings proxySettings;

  bool get hasRelayUrl => relayUrl.trim().isNotEmpty;

  AppSettings copyWith({
    String? userId,
    String? displayName,
    String? roomCode,
    String? relayUrl,
    String? avatarData,
    bool clearAvatar = false,
    String? cloudflareWorkerName,
    String? savedCloudflareToken,
    int? selectedMicDeviceId,
    String? selectedMicName,
    bool? autoGameDetect,
    bool? autoIdleEnabled,
    int? autoIdleMinutes,
    bool? notificationsEnabled,
    bool? soundEffectsEnabled,
    String? closeActionPreference,
    ProxySettings? proxySettings,
  }) {
    return AppSettings(
      userId: userId ?? this.userId,
      displayName: displayName ?? this.displayName,
      roomCode: roomCode ?? this.roomCode,
      relayUrl: relayUrl ?? this.relayUrl,
      avatarData: clearAvatar ? null : (avatarData ?? this.avatarData),
      cloudflareWorkerName: cloudflareWorkerName ?? this.cloudflareWorkerName,
      savedCloudflareToken: savedCloudflareToken ?? this.savedCloudflareToken,
      selectedMicDeviceId: selectedMicDeviceId ?? this.selectedMicDeviceId,
      selectedMicName: selectedMicName ?? this.selectedMicName,
      autoGameDetect: autoGameDetect ?? this.autoGameDetect,
      autoIdleEnabled: autoIdleEnabled ?? this.autoIdleEnabled,
      autoIdleMinutes: autoIdleMinutes ?? this.autoIdleMinutes,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      soundEffectsEnabled: soundEffectsEnabled ?? this.soundEffectsEnabled,
      closeActionPreference:
          closeActionPreference ?? this.closeActionPreference,
      proxySettings: proxySettings ?? this.proxySettings,
    );
  }
}
