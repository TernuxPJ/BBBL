import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../../core/app_controller.dart';
import '../../core/models/proxy_config.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../services/proxy_service.dart';
import 'cf_ip_scanner_dialog.dart';

/// Pure Black & White monochrome Proxy & Cloudflare Clean IP Settings dialog.
/// Supports IPv6 toggle, Disable / System / Custom proxy modes, Auto-switch failover,
/// built-in Cloudflare Clean IP Scanner, live ping/TLS checking, and Add/Edit/Delete proxies.
class ProxySettingsDialog extends StatefulWidget {
  const ProxySettingsDialog({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<ProxySettingsDialog> createState() => _ProxySettingsDialogState();
}

class _ProxySettingsDialogState extends State<ProxySettingsDialog> {
  late ProxySettings _draft;
  final Map<String, ProxyCheckResult?> _checks = <String, ProxyCheckResult?>{};
  final Set<String> _checkingIds = <String>{};

  @override
  void initState() {
    super.initState();
    _draft = widget.controller.settings.proxySettings;
    _checkAllProxies();
  }

  Future<void> _saveDraft(ProxySettings next, {bool reconnect = true}) async {
    setState(() => _draft = next);
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(proxySettings: next),
      reconnect: reconnect,
    );
  }

  Future<void> _checkAllProxies() async {
    for (final p in _draft.proxies) {
      _checkSingleProxy(p);
    }
  }

  Future<void> _checkSingleProxy(ProxyEntry entry) async {
    if (!mounted) return;
    setState(() {
      _checkingIds.add(entry.id);
      _checks[entry.id] = null;
    });
    ProxyCheckResult res =
        const ProxyCheckResult(online: false, detail: 'unavailable');
    try {
      res = await ProxyService.checkProxy(
        entry,
        relayUrl: widget.controller.settings.relayUrl,
      ).timeout(
        const Duration(seconds: 7),
        onTimeout: () =>
            const ProxyCheckResult(online: false, detail: 'timed out'),
      );
    } catch (_) {
      res = const ProxyCheckResult(online: false, detail: 'unavailable');
    } finally {
      if (mounted) {
        setState(() {
          _checkingIds.remove(entry.id);
          _checks[entry.id] = res;
        });
      }
    }
  }

  Future<void> _openIpScanner() async {
    final applied = await showBbblAnimatedDialog<bool>(
      context: context,
      barrierLabel: 'Cloudflare Clean IP Scanner',
      builder: (_) => CfIpScannerDialog(controller: widget.controller),
    );
    if (!mounted) return;
    setState(() {
      _draft = widget.controller.settings.proxySettings;
    });
    if (applied == true) {
      _checkAllProxies();
    }
  }

  Future<void> _pasteProxyFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text ?? '';
    final parsed = ProxyEntry.tryParseLink(raw);
    if (parsed == null) {
      widget.controller.showToast(
        title: 'Invalid Proxy Link',
        message:
            'Copy a cf://ip:port, socks5://, t.me/socks, or http:// link first.',
        isError: true,
      );
      return;
    }
    final nextList = <ProxyEntry>[..._draft.proxies, parsed];
    final next = _draft.copyWith(
      mode: ProxyMode.custom,
      activeProxyId: parsed.id,
      proxies: nextList,
    );
    _checkSingleProxy(parsed);
    await _saveDraft(next);
  }

  Future<void> _openEditProxyDialog({ProxyEntry? existing}) async {
    final result = await showBbblAnimatedDialog<ProxyEntry>(
      context: context,
      barrierLabel: existing == null ? 'Add proxy' : 'Edit proxy',
      builder: (_) => _EditProxyDialog(existing: existing),
    );
    if (result == null) return;

    final list = List<ProxyEntry>.from(_draft.proxies);
    final idx = list.indexWhere((p) => p.id == result.id);
    if (idx >= 0) {
      list[idx] = result;
    } else {
      list.add(result);
    }

    final next = _draft.copyWith(
      mode: ProxyMode.custom,
      activeProxyId: result.id,
      proxies: list,
    );
    _checkSingleProxy(result);
    await _saveDraft(next);
  }

  Future<void> _deleteProxy(ProxyEntry entry) async {
    final list = _draft.proxies.where((p) => p.id != entry.id).toList();
    final nextActive = _draft.activeProxyId == entry.id
        ? (list.isNotEmpty ? list.first.id : null)
        : _draft.activeProxyId;
    final next = _draft.copyWith(
      proxies: list,
      activeProxyId: nextActive,
      clearActiveProxyId: nextActive == null,
      mode: list.isEmpty && _draft.mode == ProxyMode.custom
          ? ProxyMode.disabled
          : _draft.mode,
    );
    await _saveDraft(next);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: BbblColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BbblColors.border),
      ),
      child: SizedBox(
        width: 440,
        height: 600,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 10, 8),
              child: Row(
                children: [
                  const Text(
                    'Proxy & Clean IP',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: BbblColors.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _openIpScanner,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.radar, size: 15),
                    label: const Text(
                      'IP Scanner',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 2),
                  PopupMenuButton<String>(
                    tooltip: 'More options',
                    icon: const Icon(
                      Icons.more_vert,
                      size: 19,
                      color: BbblColors.textSecondary,
                    ),
                    onSelected: (val) {
                      if (val == 'scan') _openIpScanner();
                      if (val == 'check_all') _checkAllProxies();
                      if (val == 'paste') _pasteProxyFromClipboard();
                      if (val == 'clear') {
                        _saveDraft(_draft.copyWith(
                          proxies: const [],
                          clearActiveProxyId: true,
                          mode: ProxyMode.disabled,
                        ));
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'scan',
                        child: Text('Cloudflare IP Scanner'),
                      ),
                      PopupMenuItem(
                        value: 'paste',
                        child: Text('Paste proxy link'),
                      ),
                      PopupMenuItem(
                        value: 'check_all',
                        child: Text('Check all proxies'),
                      ),
                      PopupMenuItem(
                        value: 'clear',
                        child: Text('Remove all proxies'),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Top toggles & radio modes
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Column(
                children: [
                  _checkRow(
                    label: 'Try connecting through IPv6',
                    value: _draft.tryIpv6,
                    onChanged: (v) =>
                        _saveDraft(_draft.copyWith(tryIpv6: v), reconnect: false),
                  ),
                  _radioRow(
                    label: 'Disable proxy (Direct)',
                    selected: _draft.mode == ProxyMode.disabled,
                    onTap: () =>
                        _saveDraft(_draft.copyWith(mode: ProxyMode.disabled)),
                  ),
                  _radioRow(
                    label: 'Use system proxy settings',
                    selected: _draft.mode == ProxyMode.system,
                    onTap: () =>
                        _saveDraft(_draft.copyWith(mode: ProxyMode.system)),
                  ),
                  _radioRow(
                    label: 'Use custom proxy / Cloudflare Clean IP',
                    selected: _draft.mode == ProxyMode.custom,
                    onTap: () =>
                        _saveDraft(_draft.copyWith(mode: ProxyMode.custom)),
                  ),
                  _checkRow(
                    label: 'Auto-switch proxies on failure',
                    value: _draft.autoSwitch,
                    onChanged: (v) => _saveDraft(
                      _draft.copyWith(autoSwitch: v),
                      reconnect: false,
                    ),
                  ),
                ],
              ),
            ),

            // Info banner
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
              decoration: const BoxDecoration(
                color: BbblColors.bg,
                border: Border.symmetric(
                  horizontal: BorderSide(color: BbblColors.borderSubtle),
                ),
              ),
              child: const Text(
                'Use IP Scanner to find unblocked Cloudflare edge IPs (no VPN needed), or add a SOCKS5 / HTTP proxy to tunnel BBBL WebSockets natively.',
                style: TextStyle(
                  fontSize: 12,
                  color: BbblColors.textMuted,
                  height: 1.4,
                ),
              ),
            ),

            // Saved proxies list
            Expanded(
              child: _draft.proxies.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'No proxies or Clean IPs yet',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: BbblColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Run the Cloudflare Clean IP Scanner to auto-find fast unblocked IPs, or add a SOCKS5 / HTTP proxy.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: BbblColors.textMuted,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ElevatedButton.icon(
                                  onPressed: _openIpScanner,
                                  icon: const Icon(Icons.radar, size: 15),
                                  label: const Text('Scan Clean IPs'),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  onPressed: _pasteProxyFromClipboard,
                                  child: const Text('Paste link'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: _draft.proxies.length,
                      itemBuilder: (ctx, i) => _buildProxyTile(_draft.proxies[i]),
                    ),
            ),

            // Footer
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _pasteProxyFromClipboard,
                    child: const Text('Paste link'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    onPressed: () => _openEditProxyDialog(),
                    child: const Text('Add proxy'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkRow({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      splashFactory: NoSplash.splashFactory,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: 14),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                color: BbblColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _radioRow({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      splashFactory: NoSplash.splashFactory,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          children: [
            _MonochromeRadioDot(selected: selected),
            const SizedBox(width: 14),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                color: BbblColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProxyTile(ProxyEntry entry) {
    final selected =
        _draft.mode == ProxyMode.custom && _draft.activeProxy?.id == entry.id;
    final checking = _checkingIds.contains(entry.id);
    final check = _checks[entry.id];

    String statusText;
    Color statusColor;
    if (checking) {
      statusText = 'checking...';
      statusColor = BbblColors.textMuted;
    } else if (check == null) {
      statusText = entry.note.isNotEmpty
          ? '${entry.note} · tap to test'
          : 'tap to test';
      statusColor = BbblColors.textMuted;
    } else if (check.online) {
      if (entry.type == ProxyType.cfCleanIp) {
        final tag = check.detail.isNotEmpty ? check.detail : 'clean';
        statusText = '$tag · ${check.latencyMs} ms';
      } else {
        statusText = 'online · ${check.latencyMs} ms';
      }
      statusColor = selected ? BbblColors.online : BbblColors.textSecondary;
    } else {
      statusText = check.detail.isNotEmpty ? check.detail : 'unavailable';
      statusColor = BbblColors.danger;
    }

    return InkWell(
      onTap: () => _saveDraft(
        _draft.copyWith(mode: ProxyMode.custom, activeProxyId: entry.id),
      ),
      splashFactory: NoSplash.splashFactory,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 9, 8, 9),
        child: Row(
          children: [
            _MonochromeRadioDot(selected: selected),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        entry.type.label,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: BbblColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          entry.address,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BbblTheme.monoStyle(
                            fontSize: 12.5,
                            color: BbblColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    statusText,
                    style: TextStyle(fontSize: 11.8, color: statusColor),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              icon: const Icon(
                Icons.more_vert,
                size: 18,
                color: BbblColors.textMuted,
              ),
              onSelected: (action) async {
                if (action == 'edit') {
                  await _openEditProxyDialog(existing: entry);
                } else if (action == 'check') {
                  await _checkSingleProxy(entry);
                } else if (action == 'copy') {
                  await Clipboard.setData(
                    ClipboardData(text: entry.toShareLink()),
                  );
                  widget.controller.showToast(
                    title: 'Proxy Copied',
                    message: 'Copied ${entry.type.label} link to clipboard.',
                  );
                } else if (action == 'delete') {
                  await _deleteProxy(entry);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'check', child: Text('Test ping')),
                PopupMenuItem(value: 'copy', child: Text('Copy link')),
                PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete', style: TextStyle(color: BbblColors.danger)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditProxyDialog extends StatefulWidget {
  const _EditProxyDialog({this.existing});

  final ProxyEntry? existing;

  @override
  State<_EditProxyDialog> createState() => _EditProxyDialogState();
}

class _EditProxyDialogState extends State<_EditProxyDialog> {
  late ProxyType _type;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? ProxyType.cfCleanIp;
    _hostCtrl = TextEditingController(text: e?.host ?? '');
    _portCtrl = TextEditingController(
      text: e != null
          ? '${e.port}'
          : (_type == ProxyType.cfCleanIp ? '443' : ''),
    );
    _userCtrl = TextEditingController(text: e?.username ?? '');
    _passCtrl = TextEditingController(text: e?.password ?? '');
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _onTypeChanged(ProxyType next) {
    setState(() {
      _type = next;
      final p = _portCtrl.text.trim();
      if (next == ProxyType.cfCleanIp && (p.isEmpty || p == '1080' || p == '8080')) {
        _portCtrl.text = '443';
      } else if (next == ProxyType.socks5 && p == '443') {
        _portCtrl.text = '1080';
      } else if ((next == ProxyType.http || next == ProxyType.web) && p == '443') {
        _portCtrl.text = '8080';
      }
    });
  }

  void _save() {
    final host = _hostCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim());
    if (host.isEmpty) {
      setState(() => _error = 'Enter a hostname or IP address.');
      return;
    }
    if (port == null || port <= 0 || port > 65535) {
      setState(() => _error = 'Enter a valid port (1–65535).');
      return;
    }
    final entry = ProxyEntry(
      id: widget.existing?.id ?? const Uuid().v4(),
      type: _type,
      host: host,
      port: port,
      username: _type == ProxyType.cfCleanIp ? '' : _userCtrl.text.trim(),
      password: _type == ProxyType.cfCleanIp ? '' : _passCtrl.text,
      note: widget.existing?.note ?? '',
    );
    Navigator.of(context).pop(entry);
  }

  @override
  Widget build(BuildContext context) {
    final isCfIp = _type == ProxyType.cfCleanIp;

    return Dialog(
      backgroundColor: BbblColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BbblColors.border),
      ),
      child: SizedBox(
        width: 380,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.existing == null ? 'Add proxy / Clean IP' : 'Edit proxy',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: BbblColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              for (final t in ProxyType.values)
                InkWell(
                  onTap: () => _onTypeChanged(t),
                  borderRadius: BorderRadius.circular(8),
                  splashFactory: NoSplash.splashFactory,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 4,
                    ),
                    child: Row(
                      children: [
                        _MonochromeRadioDot(selected: _type == t),
                        const SizedBox(width: 12),
                        Text(
                          t == ProxyType.cfCleanIp
                              ? 'CF IP (Cloudflare Clean IP)'
                              : t.label,
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: BbblColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                isCfIp
                    ? 'Connects directly to a clean Cloudflare edge IP with your BBBL Relay TLS SNI — bypasses filtered workers.dev IPs without needing a VPN.'
                    : 'Routes BBBL WebSocket (WSS) & Cloudflare relay traffic directly through this ${_type.label} proxy.',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: BbblColors.textMuted,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Socket address',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: BbblColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 7,
                    child: TextField(
                      controller: _hostCtrl,
                      decoration: InputDecoration(
                        labelText: isCfIp ? 'Clean IP' : 'Hostname',
                        hintText:
                            isCfIp ? '104.18.x.x or 172.67.x.x' : '127.0.0.1',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: 'Port',
                        hintText: isCfIp ? '443' : '1080',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              if (!isCfIp) ...[
                const SizedBox(height: 14),
                const Text(
                  'Credentials',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: BbblColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _userCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Username (optional)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password (optional)',
                    isDense: true,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(fontSize: 11.5, color: BbblColors.danger),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _save,
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MonochromeRadioDot extends StatelessWidget {
  const _MonochromeRadioDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 19,
      height: 19,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? Colors.white : BbblColors.textMuted,
          width: 1.8,
        ),
      ),
      alignment: Alignment.center,
      child: selected
          ? Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
              ),
            )
          : null,
    );
  }
}
