import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

class CfCleanIpResult {
  const CfCleanIpResult({
    required this.ip,
    required this.port,
    required this.latencyMs,
    required this.tcpMs,
    this.colo = '',
    this.httpStatus = 0,
  });

  final String ip;
  final int port;
  final int latencyMs;
  final int tcpMs;
  final String colo;
  final int httpStatus;

  String get address => '$ip:$port';
}

class CfIpProbeOutcome {
  const CfIpProbeOutcome({
    this.result,
    this.errorDetail = 'blocked / TLS failed',
  });

  final CfCleanIpResult? result;
  final String errorDetail;
}

class CfScanProgress {
  const CfScanProgress({
    required this.tested,
    required this.total,
    required this.results,
    required this.running,
    this.targetHost = '',
  });

  final int tested;
  final int total;
  final List<CfCleanIpResult> results;
  final bool running;
  final String targetHost;

  double get fraction => total > 0 ? (tested / total).clamp(0.0, 1.0) : 0.0;
}

class CfScanCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// Pure-Dart multi-worker Cloudflare Clean IP Scanner.
/// Performs real 3-stage verification (TCP -> TLS SNI handshake -> HTTP probe)
/// so every discovered IP is verified to pass DPI/TLS filtering for BBBL's relay.
class CfIpScannerService {
  CfIpScannerService._();

  static final Random _rng = Random.secure();

  /// Official Cloudflare HTTPS ports supported by Workers & proxied domains.
  static const List<int> cloudflareHttpsPorts = <int>[
    443,
    2053,
    2083,
    2087,
    2096,
    8443,
  ];

  /// All 14 official Cloudflare IPv4 CIDR ranges (ordered with highest
  /// clean-IP density ranges first).
  static const List<String> defaultCloudflareCidrs = <String>[
    '104.16.0.0/13',
    '104.24.0.0/14',
    '172.64.0.0/13',
    '162.159.0.0/16',
    '188.114.96.0/20',
    '141.101.64.0/18',
    '198.41.128.0/17',
    '162.158.0.0/16',
    '108.162.192.0/18',
    '103.21.244.0/22',
    '103.22.200.0/22',
    '103.31.4.0/22',
    '197.234.240.0/22',
  ];

  static const String fallbackSniHost = 'speed.cloudflare.com';

  /// Extracts a clean hostname from a BBBL Relay URL (if configured).
  static String resolveTargetHost(String? relayUrl) {
    final raw = (relayUrl ?? '').trim();
    if (raw.isEmpty) return fallbackSniHost;
    final normalized =
        raw.contains('://') ? raw : 'https://$raw';
    final uri = Uri.tryParse(normalized);
    if (uri != null && uri.host.isNotEmpty) {
      return uri.host;
    }
    return fallbackSniHost;
  }

  /// Generates a deduplicated list of candidate IPv4 addresses from [customInput]
  /// (if provided) or across all [defaultCloudflareCidrs] using stratified random sampling.
  static List<String> buildCandidateIps({
    required int sampleCount,
    String customInput = '',
  }) {
    final trimmed = customInput.trim();
    final cidrs = <_CidrRange>[];
    final explicitIps = <String>[];

    if (trimmed.isNotEmpty) {
      final tokens = trimmed
          .split(RegExp(r'[\s,;]+'))
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty);
      for (final token in tokens) {
        if (token.contains('/')) {
          final parsed = _CidrRange.tryParse(token);
          if (parsed != null) cidrs.add(parsed);
        } else {
          // Strip optional :port if user pasted ip:port
          final hostPart = token.contains(':') ? token.split(':').first : token;
          final addr = InternetAddress.tryParse(hostPart);
          if (addr != null && addr.type == InternetAddressType.IPv4) {
            explicitIps.add(addr.address);
          }
        }
      }
    }

    if (cidrs.isEmpty && explicitIps.isEmpty) {
      for (final c in defaultCloudflareCidrs) {
        final parsed = _CidrRange.tryParse(c);
        if (parsed != null) cidrs.add(parsed);
      }
    }

    final seen = <String>{};
    final result = <String>[];

    for (final ip in explicitIps) {
      if (seen.add(ip)) result.add(ip);
    }

    if (cidrs.isEmpty) return result;

    // If user entered only small custom CIDRs whose total capacity <= sampleCount,
    // enumerate them directly so nothing is missed.
    var totalCapacity = 0;
    for (final r in cidrs) {
      totalCapacity += r.usableCount;
      if (totalCapacity > sampleCount * 2) break;
    }

    if (trimmed.isNotEmpty && totalCapacity <= sampleCount) {
      for (final r in cidrs) {
        for (final ip in r.enumerateAll()) {
          if (seen.add(ip)) result.add(ip);
        }
      }
      result.shuffle(_rng);
      return result;
    }

    // Stratified sampling across all CIDRs so every Cloudflare subnet gets coverage.
    final needed = max(0, sampleCount - result.length);
    if (needed == 0) return result;

    var attempts = 0;
    final maxAttempts = needed * 8;
    var cidrIndex = 0;
    while (result.length < sampleCount && attempts < maxAttempts) {
      attempts++;
      final range = cidrs[cidrIndex % cidrs.length];
      cidrIndex++;
      final ip = range.randomIp(_rng);
      if (seen.add(ip)) {
        result.add(ip);
      }
    }

    result.shuffle(_rng);
    return result;
  }

  /// Runs a concurrent Clean IP scan and emits [CfScanProgress] updates.
  static Future<List<CfCleanIpResult>> scan({
    required int port,
    required int sampleCount,
    required int concurrency,
    required int maxLatencyMs,
    required int timeoutMs,
    required String sniHost,
    required bool isBbblRelayHost,
    String customInput = '',
    required CfScanCancelToken cancelToken,
    required void Function(CfScanProgress progress) onProgress,
  }) async {
    final candidates = buildCandidateIps(
      sampleCount: sampleCount,
      customInput: customInput,
    );
    final total = candidates.length;
    final results = <CfCleanIpResult>[];
    var tested = 0;
    var nextIndex = 0;
    var lastEmitMs = 0;
    final emitClock = Stopwatch()..start();

    void emit({bool force = false, bool running = true}) {
      final now = emitClock.elapsedMilliseconds;
      if (!force && now - lastEmitMs < 110) return;
      lastEmitMs = now;
      results.sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
      onProgress(
        CfScanProgress(
          tested: tested,
          total: total,
          results: List<CfCleanIpResult>.unmodifiable(results),
          running: running,
          targetHost: sniHost,
        ),
      );
    }

    emit(force: true, running: true);
    if (total == 0) {
      emit(force: true, running: false);
      return results;
    }

    final workerCount = concurrency.clamp(1, 64);
    final workers = <Future<void>>[];

    for (var w = 0; w < workerCount; w++) {
      workers.add(() async {
        while (!cancelToken.isCancelled) {
          if (nextIndex >= total) break;
          final ip = candidates[nextIndex++];
          final res = await probeSingleIp(
            ip: ip,
            port: port,
            sniHost: sniHost,
            isBbblRelayHost: isBbblRelayHost,
            timeoutMs: timeoutMs,
            maxLatencyMs: maxLatencyMs,
          );
          tested++;
          if (res != null && !cancelToken.isCancelled) {
            results.add(res);
          }
          emit();
        }
      }());
    }

    await Future.wait(workers);
    results.sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    emit(force: true, running: false);
    return results;
  }

  /// Probes a single IP with real TCP -> TLS (SNI) -> HTTP request.
  /// Returns null if blocked, reset by DPI, timed out, or slower than [maxLatencyMs].
  static Future<CfCleanIpResult?> probeSingleIp({
    required String ip,
    required int port,
    required String sniHost,
    required bool isBbblRelayHost,
    int timeoutMs = 2000,
    int maxLatencyMs = 1000,
  }) async {
    final outcome = await probeSingleIpDetailed(
      ip: ip,
      port: port,
      sniHost: sniHost,
      isBbblRelayHost: isBbblRelayHost,
      timeoutMs: timeoutMs,
      maxLatencyMs: maxLatencyMs,
    );
    return outcome.result;
  }

  /// Detailed 3-stage probe (TCP -> TLS SNI -> HTTP) using high-level
  /// [Socket] + [SecureSocket] so writes flush reliably on Windows.
  static Future<CfIpProbeOutcome> probeSingleIpDetailed({
    required String ip,
    required int port,
    required String sniHost,
    required bool isBbblRelayHost,
    int timeoutMs = 2500,
    int maxLatencyMs = 1500,
  }) async {
    final addr = InternetAddress.tryParse(ip);
    if (addr == null) {
      return const CfIpProbeOutcome(errorDetail: 'invalid IP');
    }

    final clampedTimeout = timeoutMs.clamp(600, 7000);
    final totalSw = Stopwatch()..start();
    Socket? tcpSocket;
    SecureSocket? secureSocket;

    try {
      // Stage 1: TCP connect
      try {
        tcpSocket = await Socket.connect(
          addr,
          port,
          timeout: Duration(milliseconds: clampedTimeout),
        ).timeout(Duration(milliseconds: clampedTimeout));
        tcpSocket.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {
        return const CfIpProbeOutcome(errorDetail: 'unreachable / TCP timeout');
      }

      final tcpMs = totalSw.elapsedMilliseconds.clamp(1, 9999);
      final remainingAfterTcp = clampedTimeout - tcpMs;
      if (remainingAfterTcp <= 150) {
        return const CfIpProbeOutcome(errorDetail: 'timed out after TCP');
      }

      // Stage 2: TLS handshake with target SNI
      try {
        secureSocket = await SecureSocket.secure(
          tcpSocket,
          host: sniHost,
        ).timeout(Duration(milliseconds: remainingAfterTcp));
        tcpSocket = null; // Owned by secureSocket now.
      } catch (_) {
        return const CfIpProbeOutcome(errorDetail: 'blocked / TLS failed');
      }

      // Stage 3: HTTP probe over the TLS tunnel
      final probePath = isBbblRelayHost ? '/health' : '/cdn-cgi/trace';
      final req = 'GET $probePath HTTP/1.1\r\n'
          'Host: $sniHost\r\n'
          'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36\r\n'
          'Accept: */*\r\n'
          'Connection: close\r\n'
          '\r\n';
      secureSocket.add(utf8.encode(req));
      await secureSocket.flush().timeout(
            Duration(milliseconds: max(300, clampedTimeout - totalSw.elapsedMilliseconds)),
          );

      final responseText = await _readProbeResponse(
        secureSocket,
        Duration(milliseconds: max(400, clampedTimeout - totalSw.elapsedMilliseconds)),
        isBbblRelayHost: isBbblRelayHost,
      );
      totalSw.stop();

      if (responseText.isEmpty || !responseText.startsWith('HTTP/')) {
        return const CfIpProbeOutcome(errorDetail: 'no HTTP response');
      }

      final latencyMs = totalSw.elapsedMilliseconds.clamp(1, 9999);
      if (latencyMs > maxLatencyMs) {
        return CfIpProbeOutcome(errorDetail: 'slow (${latencyMs}ms)');
      }

      final statusMatch =
          RegExp(r'^HTTP/\d\.\d\s+(\d{3})').firstMatch(responseText);
      final statusCode =
          statusMatch != null ? int.tryParse(statusMatch.group(1)!) ?? 0 : 0;
      if (statusCode != 200) {
        return CfIpProbeOutcome(errorDetail: 'HTTP $statusCode');
      }

      final lowerResp = responseText.toLowerCase();
      if (isBbblRelayHost &&
          !responseText.contains('"ok"') &&
          !responseText.contains('bbbl-relay') &&
          !lowerResp.contains('cf-ray:')) {
        return const CfIpProbeOutcome(errorDetail: 'invalid relay response');
      }
      if (!isBbblRelayHost &&
          !responseText.contains('colo=') &&
          !lowerResp.contains('cf-ray:')) {
        return const CfIpProbeOutcome(errorDetail: 'invalid CF response');
      }

      var colo = '';
      final rayMatch = RegExp(
        r'cf-ray\s*:\s*[0-9a-fA-F]+-([A-Z]{3})',
        caseSensitive: false,
      ).firstMatch(responseText);
      if (rayMatch != null) {
        colo = rayMatch.group(1)!.toUpperCase();
      } else {
        final coloMatch = RegExp(r'colo=([A-Z]{3})').firstMatch(responseText);
        if (coloMatch != null) {
          colo = coloMatch.group(1)!.toUpperCase();
        }
      }

      return CfIpProbeOutcome(
        result: CfCleanIpResult(
          ip: ip,
          port: port,
          latencyMs: latencyMs,
          tcpMs: tcpMs,
          colo: colo,
          httpStatus: statusCode,
        ),
        errorDetail: '',
      );
    } catch (_) {
      return const CfIpProbeOutcome(errorDetail: 'blocked / TLS failed');
    } finally {
      try {
        secureSocket?.destroy();
      } catch (_) {}
      try {
        tcpSocket?.destroy();
      } catch (_) {}
    }
  }

  static Future<String> _readProbeResponse(
    SecureSocket socket,
    Duration timeout, {
    required bool isBbblRelayHost,
  }) async {
    final completer = Completer<String>();
    final buf = <int>[];
    StreamSubscription<List<int>>? sub;

    void finish() {
      if (!completer.isCompleted) {
        completer.complete(utf8.decode(buf, allowMalformed: true));
      }
    }

    sub = socket.listen(
      (chunk) {
        buf.addAll(chunk);
        if (buf.length >= 2048) {
          finish();
          return;
        }
        if (!completer.isCompleted && buf.length >= 80) {
          final text = latin1.decode(buf);
          final headerEnd = text.indexOf('\r\n\r\n');
          if (headerEnd != -1) {
            final body = text.substring(headerEnd + 4);
            final hasExpectedBody = isBbblRelayHost
                ? (body.contains('"ok"') || body.contains('bbbl-relay'))
                : body.contains('colo=');
            if (hasExpectedBody) {
              finish();
            }
          }
        }
      },
      onError: (_) => finish(),
      onDone: finish,
      cancelOnError: true,
    );

    try {
      return await completer.future.timeout(timeout, onTimeout: () {
        return buf.isEmpty ? '' : utf8.decode(buf, allowMalformed: true);
      });
    } finally {
      try {
        await sub.cancel();
      } catch (_) {}
    }
  }
}

class _CidrRange {
  const _CidrRange(this.networkInt, this.hostCount);

  final int networkInt;
  final int hostCount;

  int get usableCount => hostCount > 2 ? hostCount - 2 : hostCount;

  static _CidrRange? tryParse(String raw) {
    final parts = raw.trim().split('/');
    if (parts.length != 2) return null;
    final prefix = int.tryParse(parts[1].trim());
    if (prefix == null || prefix < 8 || prefix > 32) return null;
    final octets = parts[0].trim().split('.');
    if (octets.length != 4) return null;
    var ipInt = 0;
    for (final o in octets) {
      final v = int.tryParse(o);
      if (v == null || v < 0 || v > 255) return null;
      ipInt = (ipInt << 8) | v;
    }
    final hostBits = 32 - prefix;
    final hostCount = 1 << hostBits;
    final mask = hostBits == 32 ? 0 : ((0xFFFFFFFF << hostBits) & 0xFFFFFFFF);
    return _CidrRange(ipInt & mask, hostCount);
  }

  String _intToIp(int value) {
    final a = (value >> 24) & 0xFF;
    final b = (value >> 16) & 0xFF;
    final c = (value >> 8) & 0xFF;
    final d = value & 0xFF;
    return '$a.$b.$c.$d';
  }

  String randomIp(Random rng) {
    if (hostCount <= 2) return _intToIp(networkInt);
    final offset = 1 + rng.nextInt(hostCount - 2);
    final candidate = networkInt + offset;
    final lastOctet = candidate & 0xFF;
    if (lastOctet == 0 || lastOctet == 255) {
      return _intToIp((candidate & 0xFFFFFF00) | (1 + rng.nextInt(254)));
    }
    return _intToIp(candidate);
  }

  Iterable<String> enumerateAll() sync* {
    if (hostCount <= 2) {
      yield _intToIp(networkInt);
      return;
    }
    for (var i = 1; i < hostCount - 1; i++) {
      final candidate = networkInt + i;
      final lastOctet = candidate & 0xFF;
      if (lastOctet == 0 || lastOctet == 255) continue;
      yield _intToIp(candidate);
    }
  }
}
