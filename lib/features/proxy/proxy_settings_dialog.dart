import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../../core/app_controller.dart';
import '../../core/models/proxy_config.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../services/proxy_service.dart';

/// Telegram Desktop-inspired Proxy Settings dialog in pure Black & White monochrome.
/// Supports IPv6 toggle, Disable / System / Custom proxy modes, Auto-switch failover,
/// live ping/status checking, tg:// & socks5:// link import, and Add/Edit/Delete proxies.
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
      res = await ProxyService.checkProxy(entry).timeout(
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

  Future<void> _pasteProxyFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text ?? '';
    final parsed = ProxyEntry.tryParseLink(raw);
    if (parsed == null) {
      widget.controller.showToast(
        title: 'Invalid Proxy Link',
        message: 'Copy a tg://proxy, t.me/socks, socks5://, or http:// link first.',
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
        width: 410,
        height: 580,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 10, 8),
              child: Row(
                children: [
                  const Text(
                    'Proxy settings',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: BbblColors.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  PopupMenuButton<String>(
                    tooltip: 'More options',
                    icon: const Icon(Icons.more_vert, size: 19, color: BbblColors.textSecondary),
                    onSelected: (val) {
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
                      PopupMenuItem(value: 'paste', child: Text('Paste proxy link')),
                      PopupMenuItem(value: 'check_all', child: Text('Check all proxies')),
                      PopupMenuItem(value: 'clear', child: Text('Remove all proxies')),
                    ],
                  ),
                ],
              ),
            ),

            // Top toggles & radio modes (exact Telegram layout)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Column(
                children: [
                  _checkRow(
                    label: 'Try connecting through IPv6',
                    value: _draft.tryIpv6,
                    onChanged: (v) => _saveDraft(_draft.copyWith(tryIpv6: v), reconnect: false),
                  ),
                  _radioRow(
                    label: 'Disable proxy',
                    selected: _draft.mode == ProxyMode.disabled,
                    onTap: () => _saveDraft(_draft.copyWith(mode: ProxyMode.disabled)),
                  ),
                  _radioRow(
                    label: 'Use system proxy settings',
                    selected: _draft.mode == ProxyMode.system,
                    onTap: () => _saveDraft(_draft.copyWith(mode: ProxyMode.system)),
                  ),
                  _radioRow(
                    label: 'Use custom proxy',
                    selected: _draft.mode == ProxyMode.custom,
                    onTap: () => _saveDraft(_draft.copyWith(mode: ProxyMode.custom)),
                  ),
                  _checkRow(
                    label: 'Auto-switch proxies',
                    value: _draft.autoSwitch,
                    onChanged: (v) => _saveDraft(_draft.copyWith(autoSwitch: v), reconnect: false),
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
                'Proxy servers help BBBL connect to your Cloudflare WSS relay if WebSockets are restricted in your region. SOCKS5 & HTTP tunnel WSS natively.',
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
                              'No proxies added yet',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: BbblColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Add a SOCKS5, HTTP, WEB, or MTPROTO proxy or paste a tg:// link.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: BbblColors.textMuted),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: _pasteProxyFromClipboard,
                              child: const Text('Paste proxy link'),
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
    final selected = _draft.mode == ProxyMode.custom && _draft.activeProxy?.id == entry.id;
    final checking = _checkingIds.contains(entry.id);
    final check = _checks[entry.id];

    String statusText;
    Color statusColor;
    if (checking) {
      statusText = 'checking...';
      statusColor = BbblColors.textMuted;
    } else if (check == null) {
      statusText = 'tap to test';
      statusColor = BbblColors.textMuted;
    } else if (check.online) {
      statusText = entry.type == ProxyType.mtproto
          ? 'online · ${check.latencyMs} ms (TG-only · chat uses Direct/System)'
          : 'online · ${check.latencyMs} ms';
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
              icon: const Icon(Icons.more_vert, size: 18, color: BbblColors.textMuted),
              onSelected: (action) async {
                if (action == 'edit') {
                  await _openEditProxyDialog(existing: entry);
                } else if (action == 'check') {
                  await _checkSingleProxy(entry);
                } else if (action == 'copy') {
                  await Clipboard.setData(ClipboardData(text: entry.toShareLink()));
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
  late final TextEditingController _secretCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? ProxyType.socks5;
    _hostCtrl = TextEditingController(text: e?.host ?? '');
    _portCtrl = TextEditingController(text: e != null ? '${e.port}' : '');
    _userCtrl = TextEditingController(text: e?.username ?? '');
    _passCtrl = TextEditingController(text: e?.password ?? '');
    _secretCtrl = TextEditingController(text: e?.secret ?? '');
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _secretCtrl.dispose();
    super.dispose();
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
      username: _userCtrl.text.trim(),
      password: _passCtrl.text,
      secret: _secretCtrl.text.trim(),
    );
    Navigator.of(context).pop(entry);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: BbblColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BbblColors.border),
      ),
      child: SizedBox(
        width: 370,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.existing == null ? 'Add proxy' : 'Edit proxy',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: BbblColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              for (final t in ProxyType.values)
                InkWell(
                  onTap: () => setState(() => _type = t),
                  borderRadius: BorderRadius.circular(8),
                  splashFactory: NoSplash.splashFactory,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: Row(
                      children: [
                        _MonochromeRadioDot(selected: _type == t),
                        const SizedBox(width: 12),
                        Text(
                          t.label,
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
                _type == ProxyType.mtproto
                    ? 'MTProto uses Telegram proxy format (server, port, secret). For full BBBL WSS tunneling, pair with SOCKS5/HTTP or enable Auto-switch.'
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
                      decoration: const InputDecoration(
                        labelText: 'Hostname',
                        hintText: '127.0.0.1 or bore.pub',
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
                      decoration: const InputDecoration(
                        labelText: 'Port',
                        hintText: '1080',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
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
              if (_type == ProxyType.mtproto)
                TextField(
                  controller: _secretCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Secret',
                    hintText: 'ee... or hex secret',
                    isDense: true,
                  ),
                )
              else ...[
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
