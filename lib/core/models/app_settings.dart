import '../constants/protocol_constants.dart';

/// Persisted user configuration for BBBL.
class AppSettings {
  const AppSettings({
    required this.userId,
    required this.displayName,
    required this.roomCode,
    required this.relayUrl,
    this.avatarData,
    this.cloudflareWorkerName = BbblConstants.defaultWorkerName,
    this.selectedMicDeviceId = -1,
    this.selectedMicName = 'System Default Microphone',
    this.sttLanguage = 'en-US',
    this.sttApiKey = '',
    this.autoGameDetect = true,
    this.autoIdleEnabled = true,
    this.autoIdleMinutes = 10,
    this.notificationsEnabled = true,
    this.soundEffectsEnabled = true,
  });

  final String userId;
  final String displayName;
  final String roomCode;
  final String relayUrl;
  final String? avatarData;
  final String cloudflareWorkerName;
  final int selectedMicDeviceId;
  final String selectedMicName;
  final String sttLanguage; // 'en-US' or 'fa-IR'
  final String sttApiKey; // Optional free Groq Whisper or OpenAI Whisper key
  final bool autoGameDetect;
  final bool autoIdleEnabled;
  final int autoIdleMinutes;
  final bool notificationsEnabled;
  final bool soundEffectsEnabled;

  bool get hasRelayUrl => relayUrl.trim().isNotEmpty;

  AppSettings copyWith({
    String? userId,
    String? displayName,
    String? roomCode,
    String? relayUrl,
    String? avatarData,
    bool clearAvatar = false,
    String? cloudflareWorkerName,
    int? selectedMicDeviceId,
    String? selectedMicName,
    String? sttLanguage,
    String? sttApiKey,
    bool? autoGameDetect,
    bool? autoIdleEnabled,
    int? autoIdleMinutes,
    bool? notificationsEnabled,
    bool? soundEffectsEnabled,
  }) {
    return AppSettings(
      userId: userId ?? this.userId,
      displayName: displayName ?? this.displayName,
      roomCode: roomCode ?? this.roomCode,
      relayUrl: relayUrl ?? this.relayUrl,
      avatarData: clearAvatar ? null : (avatarData ?? this.avatarData),
      cloudflareWorkerName: cloudflareWorkerName ?? this.cloudflareWorkerName,
      selectedMicDeviceId: selectedMicDeviceId ?? this.selectedMicDeviceId,
      selectedMicName: selectedMicName ?? this.selectedMicName,
      sttLanguage: sttLanguage ?? this.sttLanguage,
      sttApiKey: sttApiKey ?? this.sttApiKey,
      autoGameDetect: autoGameDetect ?? this.autoGameDetect,
      autoIdleEnabled: autoIdleEnabled ?? this.autoIdleEnabled,
      autoIdleMinutes: autoIdleMinutes ?? this.autoIdleMinutes,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      soundEffectsEnabled: soundEffectsEnabled ?? this.soundEffectsEnabled,
    );
  }
}
