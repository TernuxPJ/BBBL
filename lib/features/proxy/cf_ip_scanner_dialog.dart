import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../../core/app_controller.dart';
import '../../core/models/proxy_config.dart';
import '../../core/theme/bbbl_theme.dart';
import '../../services/cf_ip_scanner_service.dart';

/// Pure Black & White monochrome Cloudflare Clean IP Scanner dialog for BBBL.
/// Scans official Cloudflare IPv4 CIDRs (or custom CIDRs/IPs) using real
/// TCP -> TLS SNI -> HTTP verification and lets users apply Clean IPs in 1 click.
class CfIpScannerDialog extends StatefulWidget {
  const CfIpScannerDialog({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<CfIpScannerDialog> createState() => _CfIpScannerDialogState();
}

class _CfIpScannerDialogState extends State<CfIpScannerDialog> {
  int _port = 443;
  int _sampleCount = 100;
  int _concurrency = 24;
  int _maxLatencyMs = 800;
  bool _showCustomCidrs = false;
  late bool _useBbblRelayHost;

  final TextEditingController _customCidrCtrl = TextEditingController();

  CfScanCancelToken? _cancelToken;
  CfScanProgress _progress = const CfScanProgress(
    tested: 0,
    total: 0,
    results: <CfCleanIpResult>[],
    running: false,
  );

  bool get _hasConfiguredRelay =>
      widget.controller.settings.relayUrl.trim().isNotEmpty;

  String get _activeSniHost => _useBbblRelayHost && _hasConfiguredRelay
      ? CfIpScannerService.resolveTargetHost(widget.controller.settings.relayUrl)
      : CfIpScannerService.fallbackSniHost;

  @override
  void initState() {
    super.initState();
    _useBbblRelayHost = _hasConfiguredRelay;
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _customCidrCtrl.dispose();
    super.dispose();
  }

  Future<void> _startScan() async {
    if (_progress.running) return;
    final token = CfScanCancelToken();
    _cancelToken = token;

    final sni = _activeSniHost;
    final isRelay = _useBbblRelayHost && _hasConfiguredRelay;

    setState(() {
      _progress = CfScanProgress(
        tested: 0,
        total: _sampleCount,
        results: const <CfCleanIpResult>[],
        running: true,
        targetHost: sni,
      );
    });

    await CfIpScannerService.scan(
      port: _port,
      sampleCount: _sampleCount,
      concurrency: _concurrency,
      maxLatencyMs: _maxLatencyMs,
      timeoutMs: (_maxLatencyMs + 1000).clamp(1500, 3500),
      sniHost: sni,
      isBbblRelayHost: isRelay,
      customInput: _showCustomCidrs ? _customCidrCtrl.text : '',
      cancelToken: token,
      onProgress: (p) {
        if (!mounted) return;
        setState(() => _progress = p);
      },
    );
  }

  void _stopScan() {
    _cancelToken?.cancel();
    if (mounted) {
      setState(() {
        _progress = CfScanProgress(
          tested: _progress.tested,
          total: _progress.total,
          results: _progress.results,
          running: false,
          targetHost: _progress.targetHost,
        );
      });
    }
  }

  Future<void> _applySingleIp(CfCleanIpResult item) async {
    _cancelToken?.cancel();
    final cur = widget.controller.settings.proxySettings;
    final existingIdx = cur.proxies.indexWhere(
      (p) =>
          p.type == ProxyType.cfCleanIp &&
          p.host == item.ip &&
          p.port == item.port,
    );

    final list = List<ProxyEntry>.from(cur.proxies);
    ProxyEntry target;
    if (existingIdx >= 0) {
      target = list[existingIdx].copyWith(
        note: item.colo.isNotEmpty ? item.colo : list[existingIdx].note,
      );
      list[existingIdx] = target;
    } else {
      target = ProxyEntry(
        id: const Uuid().v4(),
        type: ProxyType.cfCleanIp,
        host: item.ip,
        port: item.port,
        note: item.colo,
      );
      list.insert(0, target);
    }

    final next = cur.copyWith(
      mode: ProxyMode.custom,
      activeProxyId: target.id,
      proxies: list,
    );
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(proxySettings: next),
      reconnect: true,
    );

    widget.controller.showToast(
      title: 'Clean IP Activated',
      message:
          'Routing BBBL via ${item.address} (${item.latencyMs} ms${item.colo.isNotEmpty ? ' · ${item.colo}' : ''}).',
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _applyTopN(int count) async {
    if (_progress.results.isEmpty) return;
    _cancelToken?.cancel();
    final top = _progress.results.take(count).toList();
    final cur = widget.controller.settings.proxySettings;
    final list = List<ProxyEntry>.from(cur.proxies);
    String? firstId;

    for (final item in top.reversed) {
      final existingIdx = list.indexWhere(
        (p) =>
            p.type == ProxyType.cfCleanIp &&
            p.host == item.ip &&
            p.port == item.port,
      );
      if (existingIdx >= 0) {
        final existing = list.removeAt(existingIdx);
        final updated = existing.copyWith(
              note: item.colo.isNotEmpty ? item.colo : existing.note,
            );
        list.insert(0, updated);
        firstId = updated.id;
      } else {
        final entry = ProxyEntry(
          id: const Uuid().v4(),
          type: ProxyType.cfCleanIp,
          host: item.ip,
          port: item.port,
          note: item.colo,
        );
        list.insert(0, entry);
        firstId = entry.id;
      }
    }

    final next = cur.copyWith(
      mode: ProxyMode.custom,
      autoSwitch: true,
      activeProxyId: firstId,
      proxies: list,
    );
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(proxySettings: next),
      reconnect: true,
    );

    widget.controller.showToast(
      title: 'Added ${top.length} Clean IPs',
      message: 'Auto-switch enabled · Active: ${top.first.address} (${top.first.latencyMs} ms).',
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _copyAllIps() async {
    if (_progress.results.isEmpty) return;
    final text = _progress.results.map((r) => r.address).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    widget.controller.showToast(
      title: 'Copied Clean IPs',
      message: 'Copied ${_progress.results.length} clean IP(s) to clipboard.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final results = _progress.results;
    final bestMs = results.isNotEmpty ? results.first.latencyMs : null;

    return Dialog(
      backgroundColor: BbblColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BbblColors.border),
      ),
      child: SizedBox(
        width: 620,
        height: 610,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Cloudflare Clean IP Scanner',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: BbblColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Real TCP + TLS SNI + HTTP check · Target: $_activeSniHost',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BbblTheme.monoStyle(
                            fontSize: 11.5,
                            color: BbblColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () {
                      _cancelToken?.cancel();
                      Navigator.of(context).pop(false);
                    },
                    icon: const Icon(
                      Icons.close,
                      size: 19,
                      color: BbblColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),

            // Controls bar
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              decoration: const BoxDecoration(
                color: BbblColors.bg,
                border: Border.symmetric(
                  horizontal: BorderSide(color: BbblColors.borderSubtle),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _compactDropdown<int>(
                        label: 'Port',
                        value: _port,
                        items: CfIpScannerService.cloudflareHttpsPorts,
                        display: (v) => '$v',
                        enabled: !_progress.running,
                        onChanged: (v) => setState(() => _port = v),
                      ),
                      _compactDropdown<int>(
                        label: 'IPs',
                        value: _sampleCount,
                        items: const [50, 100, 250, 500],
                        display: (v) => '$v',
                        enabled: !_progress.running,
                        onChanged: (v) => setState(() => _sampleCount = v),
                      ),
                      _compactDropdown<int>(
                        label: 'Threads',
                        value: _concurrency,
                        items: const [12, 24, 48, 64],
                        display: (v) => '$v',
                        enabled: !_progress.running,
                        onChanged: (v) => setState(() => _concurrency = v),
                      ),
                      _compactDropdown<int>(
                        label: 'Max ms',
                        value: _maxLatencyMs,
                        items: const [300, 500, 800, 1500],
                        display: (v) => '${v}ms',
                        enabled: !_progress.running,
                        onChanged: (v) => setState(() => _maxLatencyMs = v),
                      ),
                      if (_hasConfiguredRelay)
                        InkWell(
                          onTap: _progress.running
                              ? null
                              : () => setState(
                                    () => _useBbblRelayHost = !_useBbblRelayHost,
                                  ),
                          borderRadius: BorderRadius.circular(8),
                          splashFactory: NoSplash.splashFactory,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: BbblColors.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _useBbblRelayHost
                                    ? Colors.white
                                    : BbblColors.border,
                              ),
                            ),
                            child: Text(
                              _useBbblRelayHost ? 'SNI: My Relay' : 'SNI: CF Edge',
                              style: BbblTheme.monoStyle(
                                fontSize: 11.5,
                                color: _useBbblRelayHost
                                    ? BbblColors.textPrimary
                                    : BbblColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      InkWell(
                        onTap: _progress.running
                            ? null
                            : () => setState(
                                  () => _showCustomCidrs = !_showCustomCidrs,
                                ),
                        borderRadius: BorderRadius.circular(8),
                        splashFactory: NoSplash.splashFactory,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: BbblColors.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _showCustomCidrs
                                  ? Colors.white
                                  : BbblColors.border,
                            ),
                          ),
                          child: Text(
                            _showCustomCidrs ? 'Custom CIDR ✓' : 'Custom CIDR',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: BbblColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_showCustomCidrs) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _customCidrCtrl,
                      enabled: !_progress.running,
                      maxLines: 2,
                      style: BbblTheme.monoStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Custom CIDRs or IPs (optional — leave blank for all 14 official CF ranges)',
                        hintText: '104.18.0.0/16, 172.67.0.0/16, 188.114.96.0/20',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: _progress.total > 0
                                    ? _progress.fraction
                                    : 0.0,
                                minHeight: 5,
                                backgroundColor: BbblColors.surface,
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _progress.total == 0
                                  ? 'Ready · 14 official Cloudflare IPv4 subnets loaded'
                                  : 'Tested ${_progress.tested}/${_progress.total} · Found ${results.length} clean${bestMs != null ? ' · Best: $bestMs ms' : ''}',
                              style: BbblTheme.monoStyle(
                                fontSize: 11.5,
                                color: BbblColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      if (_progress.running)
                        OutlinedButton.icon(
                          onPressed: _stopScan,
                          icon: const Icon(Icons.stop, size: 16),
                          label: const Text('Stop'),
                        )
                      else
                        ElevatedButton.icon(
                          onPressed: _startScan,
                          icon: const Icon(Icons.radar, size: 16),
                          label: Text(
                            _progress.tested > 0 ? 'Rescan' : 'Start Scan',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            // Results list
            Expanded(
              child: results.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _progress.running
                                  ? 'Scanning Cloudflare edge IPs...'
                                  : _progress.tested > 0
                                      ? 'No clean IPs found under $_maxLatencyMs ms'
                                      : 'Find fast, unblocked Cloudflare IPs',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: BbblColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _progress.running
                                  ? 'Testing real TCP + TLS SNI + HTTP handshakes in parallel.'
                                  : _progress.tested > 0
                                      ? 'Try increasing Max ms (e.g. 1500ms), switching port (2053 / 2083 / 8443), or rescanning 250 IPs.'
                                      : 'Every result is verified with a real TLS handshake so BBBL connects even when workers.dev IPs are filtered.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                color: BbblColors.textMuted,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: results.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: BbblColors.borderSubtle),
                      itemBuilder: (ctx, i) => _buildResultRow(i + 1, results[i]),
                    ),
            ),

            // Footer
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  TextButton(
                    onPressed: results.isEmpty ? null : _copyAllIps,
                    child: const Text('Copy all'),
                  ),
                  const Spacer(),
                  if (results.isNotEmpty) ...[
                    OutlinedButton(
                      onPressed: () => _applyTopN(5),
                      child: Text(
                        'Add Top ${results.length < 5 ? results.length : 5} (Auto-switch)',
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  TextButton(
                    onPressed: () {
                      _cancelToken?.cancel();
                      Navigator.of(context).pop(false);
                    },
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultRow(int rank, CfCleanIpResult item) {
    final latencyColor = item.latencyMs <= 260
        ? BbblColors.online
        : (item.latencyMs <= 550
            ? BbblColors.textPrimary
            : BbblColors.textSecondary);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text(
              '#$rank',
              style: BbblTheme.monoStyle(
                fontSize: 11.5,
                color: BbblColors.textMuted,
              ),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Text(
                  item.address,
                  style: BbblTheme.monoStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: BbblColors.textPrimary,
                  ),
                ),
                if (item.colo.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: BbblColors.bg,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: BbblColors.border),
                    ),
                    child: Text(
                      item.colo,
                      style: BbblTheme.monoStyle(
                        fontSize: 10.5,
                        color: BbblColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Text(
            '${item.latencyMs} ms',
            style: BbblTheme.monoStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: latencyColor,
            ),
          ),
          const SizedBox(width: 10),
          IconButton(
            tooltip: 'Copy IP',
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: item.address));
              widget.controller.showToast(
                title: 'IP Copied',
                message: 'Copied ${item.address}',
              );
            },
            icon: const Icon(
              Icons.copy,
              size: 15,
              color: BbblColors.textMuted,
            ),
          ),
          const SizedBox(width: 4),
          ElevatedButton(
            onPressed: () => _applySingleIp(item),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Use', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _compactDropdown<T>({
    required String label,
    required T value,
    required List<T> items,
    required String Function(T) display,
    required bool enabled,
    required ValueChanged<T> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: BbblColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: BbblColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: const TextStyle(fontSize: 11.5, color: BbblColors.textMuted),
          ),
          DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isDense: true,
              dropdownColor: BbblColors.surface,
              style: BbblTheme.monoStyle(
                fontSize: 11.5,
                color: BbblColors.textPrimary,
              ),
              items: items
                  .map(
                    (it) => DropdownMenuItem<T>(
                      value: it,
                      child: Text(display(it)),
                    ),
                  )
                  .toList(),
              onChanged: enabled
                  ? (v) {
                      if (v != null) onChanged(v);
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
