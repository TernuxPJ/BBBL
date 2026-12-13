import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/app_controller.dart';
import '../../core/constants/app_version.dart';
import '../proxy/cf_ip_scanner_dialog.dart';
import '../proxy/proxy_settings_dialog.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../core/utils/image_compressor.dart';
import '../../services/audio_stt_service.dart';
import '../../services/cloudflare_deployer.dart';
import '../../services/proxy_service.dart';
import '../../services/ws_service.dart';
import '../../widgets/bbbl_avatar.dart';
import '../../widgets/bbbl_button.dart';
import '../../widgets/bbbl_icon.dart';
import '../../widgets/storage_meter_card.dart';

/// Comprehensive 4-tab Settings modal:
/// 1) Profile & Room  2) Cloudflare Relay & In-App Deployer  3) Audio & Voice  4) SQLite Storage & System
class SettingsModal extends StatefulWidget {
  const SettingsModal({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<SettingsModal> createState() => _SettingsModalState();
}

class _SettingsModalState extends State<SettingsModal> with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _roomCtrl;
  late final TextEditingController _relayUrlCtrl;
  late final TextEditingController _workerNameCtrl;
  final TextEditingController _cfTokenCtrl = TextEditingController();

  String? _avatarData;
  late int _selectedMicId;
  late String _selectedMicName;
  late bool _autoGameDetect;
  late bool _autoIdleEnabled;
  late bool _notificationsEnabled;
  late bool _soundEffectsEnabled;
  late String _closeActionPreference;

  bool _deploying = false;
  bool _rememberCfToken = false;
  final List<String> _deployLogs = <String>[];
  String? _deployStatusMsg;
  bool _deploySuccess = false;

  bool _testingRelay = false;
  RelayConnectionTestResult? _testResult;
  bool _newRoomDeployBanner = false;
  bool _loadingWorkers = false;
  CloudflareAccountWorkersResult? _workersResult;

  String get _normalizedInitialRoom =>
      widget.controller.settings.roomCode.trim().toUpperCase();

  String get _normalizedDraftRoom {
    final raw = _roomCtrl.text.trim().toUpperCase();
    return raw.isEmpty ? 'BBBL-01' : raw;
  }

  bool get _roomChangedNeedsNewWss {
    final oldUrl = widget.controller.settings.relayUrl.trim().toLowerCase();
    final newUrl = _relayUrlCtrl.text.trim().toLowerCase();
    if (oldUrl.isEmpty) return false;
    if (_normalizedDraftRoom == _normalizedInitialRoom) return false;
    return newUrl.isEmpty || newUrl == oldUrl;
  }

  void _startNewRoomDeployFlow({bool clearRoomIfUnchanged = false}) {
    setState(() {
      if (clearRoomIfUnchanged && _normalizedDraftRoom == _normalizedInitialRoom) {
        _roomCtrl.text = '';
      }
      _relayUrlCtrl.clear();
      _cfTokenCtrl.clear();
      _rememberCfToken = false;
      _deployLogs.clear();
      _deployStatusMsg = null;
      _deploySuccess = false;
      _testResult = null;
      _newRoomDeployBanner = true;
    });
    _tabCtrl.animateTo(1);
  }

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
    final s = widget.controller.settings;
    _nameCtrl = TextEditingController(text: s.displayName);
    _roomCtrl = TextEditingController(text: s.roomCode);
    _relayUrlCtrl = TextEditingController(text: s.relayUrl);
    _workerNameCtrl = TextEditingController(text: s.cloudflareWorkerName);
    if (s.savedCloudflareToken.isNotEmpty) {
      _cfTokenCtrl.text = s.savedCloudflareToken;
      _rememberCfToken = true;
    }
    _avatarData = s.avatarData;
    _selectedMicId = s.selectedMicDeviceId;
    _selectedMicName = s.selectedMicName;
    _autoGameDetect = s.autoGameDetect;
    _autoIdleEnabled = s.autoIdleEnabled;
    _notificationsEnabled = s.notificationsEnabled;
    _soundEffectsEnabled = s.soundEffectsEnabled;
    _closeActionPreference = s.closeActionPreference;

    widget.controller.audioStt.refreshMicrophones().then((_) {
      if (mounted) setState(() {});
    });
    widget.controller.refreshStorageStats();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _nameCtrl.dispose();
    _roomCtrl.dispose();
    _relayUrlCtrl.dispose();
    _workerNameCtrl.dispose();
    _cfTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    if (res == null || res.files.isEmpty || res.files.single.path == null) return;
    final bytes = await File(res.files.single.path!).readAsBytes();
    final compressed = ImageCompressor.compressAvatar(bytes);
    if (compressed != null && mounted) {
      setState(() => _avatarData = compressed);
    }
  }

  Future<void> _saveAndClose() async {
    if (_roomChangedNeedsNewWss) {
      final goDeploy = await showBbblAnimatedDialog<bool>(
        context: context,
        barrierLabel: 'New WSS URL Required',
        builder: (ctx) => AlertDialog(
          title: const Text('New Relay WSS URL Required'),
          content: Text(
            'You changed the room from #$_normalizedInitialRoom to #$_normalizedDraftRoom.\n\n'
            'Each Cloudflare Worker is dedicated to 1 private room. To switch or create a new room, '
            'paste a different Relay WSS URL or deploy a new Worker on another Cloudflare account.',
            style: const TextStyle(
              fontSize: 13,
              color: BbblColors.textSecondary,
              height: 1.5,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Enter New WSS / Deploy'),
            ),
          ],
        ),
      );
      if (goDeploy == true && mounted) {
        _startNewRoomDeployFlow();
      }
      return;
    }

    final cur = widget.controller.settings;
    final next = cur.copyWith(
      displayName: _nameCtrl.text.trim().isEmpty ? 'Player' : _nameCtrl.text.trim(),
      roomCode: _roomCtrl.text.trim().isEmpty
          ? 'BBBL-01'
          : _roomCtrl.text.trim().toUpperCase(),
      relayUrl: _relayUrlCtrl.text.trim(),
      cloudflareWorkerName: _workerNameCtrl.text.trim().isEmpty
          ? 'bbbl-relay'
          : _workerNameCtrl.text.trim(),
      avatarData: _avatarData,
      clearAvatar: _avatarData == null,
      selectedMicDeviceId: _selectedMicId,
      selectedMicName: _selectedMicName,
      autoGameDetect: _autoGameDetect,
      autoIdleEnabled: _autoIdleEnabled,
      notificationsEnabled: _notificationsEnabled,
      savedCloudflareToken: _rememberCfToken ? _cfTokenCtrl.text.trim() : '',
      soundEffectsEnabled: _soundEffectsEnabled,
      closeActionPreference: _closeActionPreference,
    );
    await widget.controller.updateSettings(next, reconnect: true);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _runCloudflareDeploy({bool isRedeploy = false}) async {
    setState(() {
      _deploying = true;
      _deployLogs.clear();
      _deployStatusMsg = null;
      _deploySuccess = false;
    });

    final tokenToUse = _cfTokenCtrl.text.trim();
    final result = await widget.controller.deployer.deployRelay(
      apiToken: tokenToUse,
      workerName: _workerNameCtrl.text.trim().isEmpty
          ? 'bbbl-relay'
          : _workerNameCtrl.text.trim(),
      proxySettings: widget.controller.settings.proxySettings,
      isRedeploy: isRedeploy,
      onProgress: (step) {
        if (mounted) {
          setState(() => _deployLogs.add(step));
        }
      },
    );

    if (!mounted) return;
    setState(() {
      _deploying = false;
      _deploySuccess = result.success;
      _deployStatusMsg = result.message;
      if (result.success && result.wssUrl != null) {
        _relayUrlCtrl.text = result.wssUrl!;
      }
    });

    if (result.success && result.wssUrl != null) {
      final cur = widget.controller.settings;
      setState(() => _newRoomDeployBanner = false);
      await widget.controller.updateSettings(
        cur.copyWith(
          displayName: _nameCtrl.text.trim().isEmpty ? cur.displayName : _nameCtrl.text.trim(),
          roomCode: _normalizedDraftRoom,
          relayUrl: result.wssUrl!,
          avatarData: _avatarData,
          clearAvatar: _avatarData == null,
          cloudflareWorkerName: _workerNameCtrl.text.trim().isEmpty
              ? 'bbbl-relay'
              : _workerNameCtrl.text.trim(),
          savedCloudflareToken: _rememberCfToken ? tokenToUse : '',
        ),
        reconnect: true,
      );
      if (!_rememberCfToken) {
        _cfTokenCtrl.clear();
      }
    }
  }

  Future<void> _runConnectionTest() async {
    setState(() {
      _testingRelay = true;
      _testResult = null;
    });
    final res = await widget.controller.deployer.testConnection(
      relayUrl: _relayUrlCtrl.text.trim(),
      roomCode: _roomCtrl.text.trim().isEmpty ? 'BBBL-01' : _roomCtrl.text.trim(),
      proxySettings: widget.controller.settings.proxySettings,
    );
    if (!mounted) return;
    setState(() {
      _testingRelay = false;
      _testResult = res;
    });
  }

  Future<void> _loadAccountWorkers() async {
    setState(() => _loadingWorkers = true);
    final res = await widget.controller.deployer.listAccountWorkers(
      apiToken: _cfTokenCtrl.text.trim(),
      currentRelayUrl: _relayUrlCtrl.text.trim(),
      proxySettings: widget.controller.settings.proxySettings,
    );
    if (!mounted) return;
    setState(() {
      _loadingWorkers = false;
      _workersResult = res;
    });
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showBbblAnimatedDialog<bool>(
      context: context,
      barrierLabel: 'Clear History',
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Room History?'),
        content: const Text(
          'This permanently deletes all messages and media stored in this room and frees up storage space.',
          style: TextStyle(fontSize: 13, color: BbblColors.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: BbblColors.danger, foregroundColor: Colors.white),
            child: const Text('Delete All Messages'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.controller.clearRoomHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: SizedBox(
        width: 720,
        height: 650,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const BbblIcon('settings', size: 19, color: BbblColors.accentCyan),
                  const SizedBox(width: 10),
                  const Text(
                    'BBBL Settings',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const BbblIcon('close', size: 17, color: BbblColors.textSecondary),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabCtrl,
              indicatorColor: BbblColors.accentCyan,
              labelColor: BbblColors.textPrimary,
              unselectedLabelColor: BbblColors.textMuted,
              dividerColor: BbblColors.border,
              labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              tabs: const [
                Tab(text: 'Profile & Room'),
                Tab(text: 'Cloudflare Relay'),
                Tab(text: 'Audio & Voice'),
                Tab(text: 'Database & Storage'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabCtrl,
                children: [
                  _buildProfileTab(),
                  _buildCloudflareTab(),
                  _buildAudioTab(),
                  _buildStorageTab(),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                children: [
                  Text(
                    'BBBL v${BbblVersion.version}',
                    style: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.textMuted),
                  ),
                  const Spacer(),
                  BbblAnimatedButton(
                    onTap: () => Navigator.of(context).pop(),
                    label: 'Cancel',
                    compact: true,
                  ),
                  const SizedBox(width: 10),
                  BbblAnimatedButton(
                    onTap: _saveAndClose,
                    label: 'Save & Connect',
                    iconName: 'check',
                    isPrimary: true,
                    compact: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileTab() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            BbblAvatar(
              displayName: _nameCtrl.text,
              avatarData: _avatarData,
              size: 58,
            ),
            const SizedBox(width: 16),
            OutlinedButton.icon(
              onPressed: _pickAvatar,
              icon: const BbblIcon('photo', size: 15, color: BbblColors.accentCyan),
              label: const Text('Upload Avatar'),
            ),
            if (_avatarData != null) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => setState(() => _avatarData = null),
                child: const Text('Remove', style: TextStyle(color: BbblColors.danger)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Your Display Name',
                  helperText: 'Change your name or avatar anytime in this room.',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: TextField(
                controller: _roomCtrl,
                decoration: const InputDecoration(
                  labelText: 'Private Room Code (Max 2 People)',
                  hintText: 'BBBL-01',
                  helperText: 'Changing room requires a new Relay WSS URL.',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        ),
        if (_roomChangedNeedsNewWss) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: BbblColors.bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: BbblColors.warning),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Room changed (#$_normalizedInitialRoom → #$_normalizedDraftRoom) — New WSS URL required',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: BbblColors.warning,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Each Cloudflare Worker supports only 1 room. Paste a different Relay WSS URL below, or deploy a new Worker on another Cloudflare account.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: BbblColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _relayUrlCtrl,
                  onChanged: (_) => setState(() {}),
                  style: BbblTheme.monoStyle(fontSize: 12, color: BbblColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'New Relay WSS URL',
                    hintText: 'wss://new-worker.<other-account>.workers.dev/ws',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _startNewRoomDeployFlow(),
                  icon: const BbblIcon('cloud', size: 14, color: BbblColors.textPrimary),
                  label: const Text('Deploy New Room on Another Cloudflare Account'),
                ),
              ],
            ),
          ),
        ] else ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => _startNewRoomDeployFlow(clearRoomIfUnchanged: true),
              icon: const BbblIcon('cloud', size: 14, color: BbblColors.textPrimary),
              label: const Text('Create New Room (Deploy on Another Account)'),
            ),
          ),
        ],
        const SizedBox(height: 16),
        _switchRow(
          title: 'Automatic Native Windows Game Detection',
          subtitle:
              'Discord Detectable DB: ${widget.controller.gameDetector.loadedGameCount} Windows games (${widget.controller.gameDetector.databaseSource})',
          value: _autoGameDetect,
          onChanged: (v) => setState(() => _autoGameDetect = v),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () async {
                await widget.controller.syncGameDatabase();
                if (mounted) setState(() {});
              },
              icon: const BbblIcon('refresh', size: 14, color: BbblColors.accentCyan),
              label: const Text('Sync Discord Detectable Game List from GitHub'),
            ),
          ),
        ),
        _switchRow(
          title: 'Auto-Idle Presence',
          subtitle: 'Automatically sets status to Idle after 10 minutes of keyboard/mouse inactivity',
          value: _autoIdleEnabled,
          onChanged: (v) => setState(() => _autoIdleEnabled = v),
        ),
        _switchRow(
          title: 'Desktop Notifications',
          subtitle: 'Show floating Windows desktop popups for messages, nudges, and plans (off by default)',
          value: _notificationsEnabled,
          onChanged: (v) => setState(() => _notificationsEnabled = v),
        ),
        _switchRow(
          title: 'Alert Sound Chimes',
          subtitle: 'Play subtle Windows chime on nudges and incoming messages',
          value: _soundEffectsEnabled,
          onChanged: (v) => setState(() => _soundEffectsEnabled = v),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: BbblColors.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: BbblColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Close Button Action',
                style: TextStyle(
                  fontFamily: BbblTheme.fontSans,
                  fontFamilyFallback: BbblTheme.fontFallback,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: BbblColors.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Choose what happens when you click the window close button',
                style: TextStyle(
                  fontFamily: BbblTheme.fontSans,
                  fontFamilyFallback: BbblTheme.fontFallback,
                  fontSize: 11.5,
                  color: BbblColors.textSecondary,
                ),
              ),
              const SizedBox(height: 9),
              Row(
                children: [
                  for (final opt in const [
                    ('ask', 'Ask Every Time'),
                    ('tray', 'Minimize to Tray'),
                    ('quit', 'Quit BBBL'),
                  ])
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: opt.$1 == 'quit' ? 0 : 6),
                        child: InkWell(
                          onTap: () => setState(() => _closeActionPreference = opt.$1),
                          borderRadius: BorderRadius.circular(8),
                          splashFactory: NoSplash.splashFactory,
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _closeActionPreference == opt.$1
                                  ? Colors.white
                                  : BbblColors.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _closeActionPreference == opt.$1
                                    ? Colors.white
                                    : BbblColors.border,
                              ),
                            ),
                            child: Text(
                              opt.$2,
                              style: TextStyle(
                                fontFamily: BbblTheme.fontSans,
                                fontFamilyFallback: BbblTheme.fontFallback,
                                fontSize: 11.2,
                                fontWeight: FontWeight.w600,
                                color: _closeActionPreference == opt.$1
                                    ? BbblColors.bg
                                    : BbblColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCloudflareTab() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (_newRoomDeployBanner) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: BbblColors.bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: BbblColors.warning),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Setting up New Room #$_normalizedDraftRoom',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: BbblColors.warning,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Paste a different Relay WSS URL below, OR paste an API Token from another Cloudflare account and click "Deploy Relay Now" to create a fresh Worker.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: BbblColors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
        const Text(
          'Active Relay Endpoint',
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _relayUrlCtrl,
                style: BbblTheme.monoStyle(fontSize: 12, color: BbblColors.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'wss://bbbl-relay.<your-subdomain>.workers.dev/ws',
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _testingRelay ? null : _runConnectionTest,
              icon: _testingRelay
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const BbblIcon('refresh', size: 15, color: BbblColors.accentCyan),
              label: const Text('Test Connection'),
            ),
          ],
        ),
        if (_testResult != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: (_testResult!.success ? BbblColors.online : BbblColors.danger)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: _testResult!.success ? BbblColors.online : BbblColors.danger,
              ),
            ),
            child: Text(
              _testResult!.summary,
              style: BbblTheme.monoStyle(
                fontSize: 11.5,
                color: _testResult!.success ? BbblColors.online : BbblColors.danger,
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                await showBbblAnimatedDialog<void>(
                  context: context,
                  barrierLabel: 'Proxy settings',
                  builder: (_) => ProxySettingsDialog(controller: widget.controller),
                );
                if (mounted) setState(() {});
              },
              icon: const BbblIcon('shield', size: 15, color: BbblColors.textPrimary),
              label: const Text('Proxy Settings (CF IP / SOCKS5 / HTTP)'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                await showBbblAnimatedDialog<bool>(
                  context: context,
                  barrierLabel: 'Cloudflare Clean IP Scanner',
                  builder: (_) => CfIpScannerDialog(controller: widget.controller),
                );
                if (mounted) setState(() {});
              },
              icon: const Icon(Icons.radar, size: 15, color: BbblColors.textPrimary),
              label: const Text('IP Scanner'),
            ),
            Text(
              'Route: ${ProxyService.describeRoute(widget.controller.settings.proxySettings)}',
              overflow: TextOverflow.ellipsis,
              style: BbblTheme.monoStyle(fontSize: 11, color: BbblColors.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: BbblColors.bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: BbblColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  BbblIcon('cloud', size: 17, color: BbblColors.accentCyan),
                  SizedBox(width: 8),
                  Text(
                    '1-Click Relay Deployer',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Paste a Cloudflare API Token ("Edit Cloudflare Workers" template). BBBL automatically sets up your private relay and fills in your live connection URL.',
                style: TextStyle(fontSize: 11.5, color: BbblColors.textSecondary, height: 1.45),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 175,
                    child: TextField(
                      controller: _workerNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Worker Name',
                        hintText: 'bbbl-relay',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _cfTokenCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Cloudflare API Token',
                        hintText: 'Paste token here...',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              InkWell(
                onTap: () => setState(() => _rememberCfToken = !_rememberCfToken),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: Checkbox(
                          value: _rememberCfToken,
                          onChanged: (v) => setState(() => _rememberCfToken = v ?? false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Remember API Token locally for 1-click Redeploy',
                        style: TextStyle(fontSize: 11.5, color: BbblColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    onPressed: _deploying ? null : () => _runCloudflareDeploy(isRedeploy: false),
                    icon: _deploying
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: BbblColors.bg),
                          )
                        : const BbblIcon('cloud', size: 15, color: BbblColors.bg),
                    label: Text(_deploying ? 'Deploying Relay...' : 'Deploy Relay Now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _deploying ? null : () => _runCloudflareDeploy(isRedeploy: true),
                    icon: const BbblIcon('refresh', size: 15, color: BbblColors.textPrimary),
                    label: Text(_deploying ? 'Updating...' : 'Redeploy / Update Worker'),
                  ),
                ],
              ),
              if (_deployLogs.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: BbblColors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: BbblColors.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _deployLogs
                        .map((line) => Text(
                              line,
                              style: BbblTheme.monoStyle(
                                fontSize: 11,
                                color: BbblColors.textSecondary,
                              ),
                            ))
                        .toList(),
                  ),
                ),
              ],
              if (_deployStatusMsg != null) ...[
                const SizedBox(height: 10),
                Text(
                  _deployStatusMsg!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _deploySuccess ? BbblColors.online : BbblColors.danger,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAudioTab() {
    final stt = widget.controller.audioStt;
    final devices = stt.devices;
    final healthColor = stt.health == MicHealthState.ready || stt.health == MicHealthState.recording
        ? BbblColors.online
        : (stt.health == MicHealthState.permissionDenied ||
                stt.health == MicHealthState.noMicrophone
            ? BbblColors.danger
            : BbblColors.warning);

    final safeDevices = devices.isNotEmpty
        ? devices
        : const <AudioInputDevice>[
            AudioInputDevice(deviceId: -1, name: 'Default System Microphone'),
          ];
    final validSelectedId = safeDevices.any((d) => d.deviceId == _selectedMicId)
        ? _selectedMicId
        : safeDevices.first.deviceId;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        // Live Microphone Health Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: BbblColors.bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: healthColor.withValues(alpha: 0.45)),
          ),
          child: Row(
            children: [
              BbblIcon(
                stt.health == MicHealthState.permissionDenied ||
                        stt.health == MicHealthState.noMicrophone
                    ? 'mic_off'
                    : 'mic',
                size: 20,
                color: healthColor,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _micHealthLabel(stt.health),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: healthColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      stt.statusDetail,
                      style: const TextStyle(fontSize: 12, color: BbblColors.textSecondary),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await stt.refreshMicrophones();
                  if (mounted) setState(() {});
                },
                icon: const BbblIcon('refresh', size: 14, color: BbblColors.accentCyan),
                label: const Text('Refresh'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Microphone Selector Dropdown
        DropdownButtonFormField<int>(
          initialValue: validSelectedId,
          dropdownColor: BbblColors.surfaceElevated,
          iconEnabledColor: BbblColors.textSecondary,
          style: const TextStyle(fontSize: 13, color: BbblColors.textPrimary),
          decoration: const InputDecoration(labelText: 'Active Microphone Input Device'),
          items: safeDevices
              .map((d) => DropdownMenuItem<int>(
                    value: d.deviceId,
                    child: Text(
                      d.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: BbblColors.textPrimary),
                    ),
                  ))
              .toList(),
          onChanged: (val) {
            if (val == null) return;
            final match = safeDevices.firstWhere(
              (d) => d.deviceId == val,
              orElse: () => safeDevices.first,
            );
            setState(() {
              _selectedMicId = match.deviceId;
              _selectedMicName = match.name;
            });
          },
        ),
        const SizedBox(height: 16),

        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: BbblColors.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: BbblColors.borderSubtle),
          ),
          child: const Text(
            'Voice Messages: Click the microphone button in chat to record and send native WAV voice messages with live waveform playback.',
            style: TextStyle(fontSize: 12, color: BbblColors.textSecondary, height: 1.45),
          ),
        ),
        const SizedBox(height: 16),

        // Privacy launcher + Test Chime preview
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: stt.openMicrophonePrivacySettings,
              icon: const BbblIcon('shield', size: 15, color: BbblColors.accentCyan),
              label: const Text('Windows Mic Privacy Settings'),
            ),
            OutlinedButton.icon(
              onPressed: () => widget.controller.playTestChime(),
              icon: const BbblIcon('nudge', size: 15, color: BbblColors.accentCyan),
              label: const Text('Test Telegram Notification & Chime'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStorageTab() {
    final ctrl = widget.controller;
    final isConn = ctrl.connectionState == WsConnectionState.connected;
    final workersRes = _workersResult;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        StorageMeterCard(
          stats: ctrl.storageStats,
          compact: false,
          relayUrl: _relayUrlCtrl.text.trim().isNotEmpty
              ? _relayUrlCtrl.text.trim()
              : ctrl.settings.relayUrl,
          roomCode: _roomCtrl.text.trim().isNotEmpty
              ? _roomCtrl.text.trim()
              : ctrl.settings.roomCode,
          isConnected: isConn,
          onRefresh: () async {
            await ctrl.refreshStorageStats();
            if (mounted) setState(() {});
          },
          onClearHistory: _confirmClearHistory,
        ),
        const SizedBox(height: 16),

        // Cloudflare Account Workers Inspector (shows all Workers on account & highlights active DB)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: BbblColors.bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BbblColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: BbblColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BbblColors.border),
                    ),
                    child: const Center(
                      child: BbblIcon('cloud', size: 15, color: BbblColors.textPrimary),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cloudflare Account Workers',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: BbblColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Inspect all Workers on your Cloudflare account and verify which SQLite DB is active',
                          style: TextStyle(fontSize: 11.2, color: BbblColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _loadingWorkers ? null : _loadAccountWorkers,
                    icon: _loadingWorkers
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const BbblIcon('refresh', size: 13, color: BbblColors.textPrimary),
                    label: Text(_loadingWorkers ? 'Loading...' : 'Load Workers'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              if (workersRes != null) ...[
                const SizedBox(height: 12),
                Text(
                  workersRes.success
                      ? '${workersRes.message}${workersRes.subdomain.isNotEmpty ? ' • ${workersRes.subdomain}.workers.dev' : ''}'
                      : workersRes.message,
                  style: TextStyle(
                    fontSize: 11.8,
                    fontWeight: FontWeight.w600,
                    color: workersRes.success ? BbblColors.textSecondary : BbblColors.danger,
                  ),
                ),
                if (workersRes.workers.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (final w in workersRes.workers)
                    Container(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: w.isActiveRelay
                            ? BbblColors.surfaceElevated
                            : BbblColors.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: w.isActiveRelay ? BbblColors.primary : BbblColors.borderSubtle,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      w.name,
                                      style: BbblTheme.monoStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: BbblColors.textPrimary,
                                      ),
                                    ),
                                    if (w.isActiveRelay) ...[
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: BbblColors.primary,
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: const Text(
                                          'ACTIVE DB',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            color: BbblColors.bg,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                if (w.wssUrl.isNotEmpty)
                                  Text(
                                    w.wssUrl,
                                    overflow: TextOverflow.ellipsis,
                                    style: BbblTheme.monoStyle(
                                      fontSize: 10.5,
                                      color: BbblColors.textMuted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (!w.isActiveRelay && w.wssUrl.isNotEmpty)
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _relayUrlCtrl.text = w.wssUrl;
                                  _workerNameCtrl.text = w.name;
                                });
                                _tabCtrl.animateTo(1);
                              },
                              child: const Text('Use'),
                            ),
                        ],
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _switchRow({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: value ? BbblColors.primary.withValues(alpha: 0.08) : BbblColors.bg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: value ? BbblColors.primary.withValues(alpha: 0.35) : BbblColors.borderSubtle,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: BbblColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 11.5, color: BbblColors.textMuted),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            activeTrackColor: BbblColors.primary,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  String _micHealthLabel(MicHealthState state) {
    switch (state) {
      case MicHealthState.ready:
        return 'Microphone Ready';
      case MicHealthState.noMicrophone:
        return 'No Microphone Found';
      case MicHealthState.permissionDenied:
        return 'Microphone Permission Denied';
      case MicHealthState.recording:
        return 'Recording Audio...';
      case MicHealthState.error:
        return 'Microphone Error';
    }
  }
}
