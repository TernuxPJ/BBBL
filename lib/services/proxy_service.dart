import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import '../core/models/proxy_config.dart';
import 'cf_ip_scanner_service.dart';

class ProxyCheckResult {
  const ProxyCheckResult({
    required this.online,
    this.latencyMs,
    this.detail = '',
  });

  final bool online;
  final int? latencyMs;
  final String detail;
}

class ProxyHttpResponse {
  const ProxyHttpResponse({
    required this.statusCode,
    required this.body,
    this.routeLabel = 'Direct',
  });

  final int statusCode;
  final String body;
  final String routeLabel;
}

/// Pure Dart native proxy tunnel, Cloudflare Clean IP SNI router & latency engine for BBBL.
/// Uses [RawSocket] + [RawSecureSocket.secure] with subscription handoff so
/// upgrading a tunneled SOCKS5/HTTP/CF-IP socket to TLS + WebSocket never cancels
/// or prematurely terminates the underlying TCP connection.
class ProxyService {
  ProxyService._();

  static final Random _rng = Random.secure();
  static ProxyEntry? _cachedSystemProxy;
  static DateTime? _cachedSystemProxyAt;

  /// Downloads binary media bytes with live progress reporting (supports direct + HTTP/HTTPS proxy).
  static Future<Uint8List> downloadBytesWithProgress(
    Uri uri,
    ProxySettings settings, {
    void Function(int received, int total)? onProgress,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      if (settings.mode == ProxyMode.system) {
        final sysProxy = await _detectSystemProxy();
        if (sysProxy != null && sysProxy.type != ProxyType.socks5 && sysProxy.type != ProxyType.cfCleanIp) {
          client.findProxy = (_) => 'PROXY ${sysProxy.host}:${sysProxy.port}';
        }
      } else if (settings.mode == ProxyMode.custom) {
        final active = settings.activeProxy;
        if (active != null && active.type == ProxyType.http) {
          client.findProxy = (_) => 'PROXY ${active.host}:${active.port}';
        }
      }

      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set('User-Agent', 'BBBL-Desktop/1.0');
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        throw HttpException('Media download failed (HTTP ${resp.statusCode})');
      }
      final total = resp.contentLength > 0 ? resp.contentLength : 0;
      final builder = BytesBuilder(copy: false);
      int received = 0;
      await for (final chunk in resp.timeout(timeout)) {
        builder.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total > 0 ? total : received);
      }
      return builder.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  /// Returns a human-readable label for the current active proxy route.
  static String describeRoute(ProxySettings settings) {
    if (settings.mode == ProxyMode.disabled) return 'Direct';
    if (settings.mode == ProxyMode.system) return 'System Proxy';
    final active = settings.activeProxy;
    if (active == null) return 'Direct (no custom proxy selected)';
    return '${active.type.label} ${active.address}';
  }

  /// Opens a `dart:io` [WebSocket] using the configured [ProxySettings].
  static Future<WebSocket> connectWebSocket(
    Uri uri,
    ProxySettings settings, {
    void Function(ProxyEntry used)? onProxySelected,
  }) async {
    if (settings.mode == ProxyMode.disabled) {
      try {
        return await WebSocket.connect(uri.toString())
            .timeout(const Duration(seconds: 12));
      } catch (_) {
        // If direct TLS/WSS is interrupted (e.g. DPI/SNI reset) and Windows has a
        // system proxy active (v2rayN, Clash, OryvexVPN, Nekoray), retry via it.
        final sysProxy = await _detectSystemProxy();
        if (sysProxy != null) {
          try {
            final ws = await _connectWebSocketViaProxy(uri, sysProxy);
            onProxySelected?.call(sysProxy);
            return ws;
          } catch (_) {
            // Fall through to report the original error clearly.
          }
        }
        rethrow;
      }
    }

    if (settings.mode == ProxyMode.system) {
      final sysProxy = await _detectSystemProxy();
      if (sysProxy != null) {
        final ws = await _connectWebSocketViaProxy(uri, sysProxy);
        onProxySelected?.call(sysProxy);
        return ws;
      }
      return WebSocket.connect(uri.toString())
          .timeout(const Duration(seconds: 12));
    }

    // Custom proxy / CF Clean IP mode
    final candidates = _buildCandidates(settings);
    if (candidates.isEmpty) {
      return WebSocket.connect(uri.toString())
          .timeout(const Duration(seconds: 12));
    }

    Object? lastError;
    for (final proxy in candidates) {
      try {
        final ws = await _connectWebSocketViaProxy(uri, proxy);
        onProxySelected?.call(proxy);
        return ws;
      } catch (e) {
        lastError = e;
        if (!settings.autoSwitch) rethrow;
      }
    }

    if (settings.autoSwitch) {
      final sysProxy = await _detectSystemProxy();
      if (sysProxy != null) {
        try {
          final ws = await _connectWebSocketViaProxy(uri, sysProxy);
          onProxySelected?.call(sysProxy);
          return ws;
        } catch (e) {
          lastError = e;
        }
      }
      try {
        return await WebSocket.connect(uri.toString())
            .timeout(const Duration(seconds: 12));
      } catch (e) {
        lastError = e;
      }
    }

    throw lastError ?? StateError('All configured proxies failed to connect.');
  }

  /// Performs an HTTP/HTTPS GET request routed through [ProxySettings]
  /// (Direct, Windows System Proxy, Cloudflare Clean IP, HTTP/WEB CONNECT, or SOCKS5).
  static Future<ProxyHttpResponse> httpGet(
    Uri uri,
    ProxySettings settings, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (settings.mode == ProxyMode.disabled) {
      try {
        return await _directHttpGet(uri, headers: headers, timeout: timeout);
      } catch (_) {
        final sysProxy = await _detectSystemProxy();
        if (sysProxy != null) {
          try {
            return await _httpGetViaProxy(
              uri,
              sysProxy,
              headers: headers,
              timeout: timeout,
            );
          } catch (_) {}
        }
        rethrow;
      }
    }

    if (settings.mode == ProxyMode.system) {
      final sysProxy = await _detectSystemProxy();
      if (sysProxy != null) {
        return _httpGetViaProxy(
          uri,
          sysProxy,
          headers: headers,
          timeout: timeout,
        );
      }
      return _directHttpGet(uri, headers: headers, timeout: timeout);
    }

    final candidates = _buildCandidates(settings);
    if (candidates.isEmpty) {
      return _directHttpGet(uri, headers: headers, timeout: timeout);
    }

    Object? lastError;
    for (final proxy in candidates) {
      try {
        final res = await _httpGetViaProxy(
          uri,
          proxy,
          headers: headers,
          timeout: timeout,
        );
        if (settings.autoSwitch &&
            proxy.type == ProxyType.cfCleanIp &&
            (res.statusCode == 403 || res.statusCode >= 500)) {
          lastError = SocketException(
            'CF IP ${proxy.address} returned HTTP ${res.statusCode}',
          );
          continue;
        }
        return res;
      } catch (e) {
        lastError = e;
        if (!settings.autoSwitch) rethrow;
      }
    }

    if (settings.autoSwitch) {
      final sysProxy = await _detectSystemProxy();
      if (sysProxy != null) {
        try {
          return await _httpGetViaProxy(
            uri,
            sysProxy,
            headers: headers,
            timeout: timeout,
          );
        } catch (e) {
          lastError = e;
        }
      }
      try {
        return await _directHttpGet(uri, headers: headers, timeout: timeout);
      } catch (e) {
        lastError = e;
      }
    }

    throw lastError ?? StateError('All configured proxies failed for HTTP GET.');
  }

  static List<ProxyEntry> _buildCandidates(ProxySettings settings) {
    final candidates = <ProxyEntry>[];
    final active = settings.activeProxy;
    if (active != null) candidates.add(active);
    if (settings.autoSwitch) {
      for (final p in settings.proxies) {
        if (active == null || p.id != active.id) {
          candidates.add(p);
        }
      }
    }
    return candidates;
  }

  /// Checks live proxy / Cloudflare Clean IP reachability & handshake latency (ms).
  /// For [ProxyType.cfCleanIp], performs a real TCP + TLS SNI + HTTP probe so DPI
  /// blocks are accurately detected.
  static Future<ProxyCheckResult> checkProxy(
    ProxyEntry proxy, {
    String? relayUrl,
  }) async {
    final host = proxy.host.trim();
    if (host.isEmpty || proxy.port <= 0 || proxy.port > 65535) {
      return const ProxyCheckResult(online: false, detail: 'invalid address');
    }

    if (proxy.type == ProxyType.cfCleanIp) {
      try {
        final hasRelay = (relayUrl ?? '').trim().isNotEmpty;
        final sniHost = CfIpScannerService.resolveTargetHost(relayUrl);
        final outcome = await CfIpScannerService.probeSingleIpDetailed(
          ip: host,
          port: proxy.port,
          sniHost: sniHost,
          isBbblRelayHost: hasRelay,
          timeoutMs: 5000,
          maxLatencyMs: 5000,
        ).timeout(const Duration(seconds: 6));
        final res = outcome.result;
        if (res == null) {
          return ProxyCheckResult(
            online: false,
            detail: outcome.errorDetail,
          );
        }
        final detail = res.colo.isNotEmpty ? 'clean · ${res.colo}' : 'clean';
        return ProxyCheckResult(
          online: true,
          latencyMs: res.latencyMs,
          detail: detail,
        );
      } catch (_) {
        return const ProxyCheckResult(online: false, detail: 'timed out');
      }
    }

    try {
      return await _checkProxyDirect(proxy, host)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return const ProxyCheckResult(online: false, detail: 'timed out');
    }
  }

  static Future<ProxyCheckResult> _checkProxyDirect(
    ProxyEntry proxy,
    String host,
  ) async {
    // Resolve IPv4 first so Windows doesn't hang on unreachable AAAA records.
    dynamic target = InternetAddress.tryParse(host);
    if (target == null) {
      try {
        final v4 = await InternetAddress.lookup(
          host,
          type: InternetAddressType.IPv4,
        ).timeout(const Duration(seconds: 2));
        if (v4.isNotEmpty) target = v4.first;
      } catch (_) {}
    }
    target ??= host;

    final sw = Stopwatch()..start();
    RawSocket? rawSocket;
    StreamSubscription<RawSocketEvent>? sub;
    try {
      rawSocket = await RawSocket.connect(
        target,
        proxy.port,
        timeout: const Duration(seconds: 4),
      ).timeout(const Duration(seconds: 4));

      if (proxy.type == ProxyType.socks5) {
        final reader = _RawSocketReader(rawSocket);
        sub = reader.subscription;
        final hasAuth = proxy.username.isNotEmpty || proxy.password.isNotEmpty;
        await _rawWriteAll(
          rawSocket,
          hasAuth ? const [0x05, 0x02, 0x00, 0x02] : const [0x05, 0x01, 0x00],
        );
        final resp =
            await reader.readExact(2).timeout(const Duration(seconds: 3));
        if (resp[0] != 0x05 || resp[1] == 0xFF) {
          return const ProxyCheckResult(online: false, detail: 'SOCKS5 rejected');
        }
      }

      sw.stop();
      final ms = sw.elapsedMilliseconds.clamp(1, 9999);
      return ProxyCheckResult(
        online: true,
        latencyMs: ms,
        detail: 'online',
      );
    } catch (_) {
      return const ProxyCheckResult(online: false, detail: 'unavailable');
    } finally {
      try {
        await sub?.cancel();
      } catch (_) {}
      try {
        rawSocket?.close();
      } catch (_) {}
    }
  }

  /// Creates an [HttpClient] configured with the active HTTP/system proxy (if applicable).
  static Future<HttpClient> createHttpClient(ProxySettings settings) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    ProxyEntry? p;
    if (settings.mode == ProxyMode.custom) {
      p = settings.activeProxy;
      if (p == null || (p.type != ProxyType.http && p.type != ProxyType.web)) {
        p = await _detectSystemProxy();
      }
    } else {
      p = await _detectSystemProxy();
    }
    if (p != null && (p.type == ProxyType.http || p.type == ProxyType.web)) {
      final host = p.host;
      final port = p.port;
      client.findProxy = (_) => 'PROXY $host:$port';
      if (p.username.isNotEmpty) {
        client.addProxyCredentials(
          host,
          port,
          '',
          HttpClientBasicCredentials(p.username, p.password),
        );
      }
    }
    return client;
  }

  static Future<ProxyHttpResponse> _directHttpGet(
    Uri uri, {
    Map<String, String>? headers,
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      headers?.forEach((k, v) => req.headers.set(k, v));
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      return ProxyHttpResponse(
        statusCode: res.statusCode,
        body: body,
        routeLabel: 'Direct',
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<ProxyEntry?> _detectSystemProxy() async {
    final now = DateTime.now();
    if (_cachedSystemProxyAt != null &&
        now.difference(_cachedSystemProxyAt!).inSeconds < 15) {
      return _cachedSystemProxy;
    }
    final detected = await _detectSystemProxyUncached();
    _cachedSystemProxy = detected;
    _cachedSystemProxyAt = now;
    return detected;
  }

  static Future<ProxyEntry?> _detectSystemProxyUncached() async {
    for (final key in const [
      'ALL_PROXY',
      'HTTPS_PROXY',
      'HTTP_PROXY',
      'all_proxy',
      'https_proxy',
      'http_proxy',
    ]) {
      final val = Platform.environment[key];
      if (val != null && val.trim().isNotEmpty) {
        final parsed = ProxyEntry.tryParseLink(val.trim());
        if (parsed != null) return parsed;
      }
    }

    if (Platform.isWindows) {
      try {
        final enableRes = await Process.run('reg', [
          'query',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
          '/v',
          'ProxyEnable',
        ]);
        if (!enableRes.stdout.toString().contains('0x1')) return null;

        final srvRes = await Process.run('reg', [
          'query',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
          '/v',
          'ProxyServer',
        ]);
        final match = RegExp(r'ProxyServer\s+REG_SZ\s+(.+)')
            .firstMatch(srvRes.stdout.toString());
        if (match == null) return null;
        final raw = match.group(1)!.trim();
        if (raw.contains('=')) {
          // Prefer socks, then https, then http
          final map = <String, String>{};
          for (final seg in raw.split(';')) {
            final kv = seg.split('=');
            if (kv.length == 2) {
              map[kv[0].trim().toLowerCase()] = kv[1].trim();
            }
          }
          for (final k in const ['socks', 'https', 'http']) {
            final addr = map[k];
            if (addr != null && addr.isNotEmpty) {
              final prefix = k == 'socks' ? 'socks5://' : 'http://';
              final parsed = ProxyEntry.tryParseLink('$prefix$addr');
              if (parsed != null) return parsed;
            }
          }
        } else {
          final parsed = ProxyEntry.tryParseLink(
            raw.contains('://') ? raw : 'http://$raw',
          );
          if (parsed != null) return parsed;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Opens a raw TCP connection via [proxy] (Cloudflare Clean IP, SOCKS5, or HTTP CONNECT)
  /// to [targetHost]:[targetPort] and optionally upgrades it to TLS via [RawSecureSocket.secure]
  /// with proper subscription handoff (never closing the socket!).
  static Future<({RawSocket socket, _RawSocketReader reader})> _openTunneledRawSocket({
    required ProxyEntry proxy,
    required String targetHost,
    required int targetPort,
    required bool isSecure,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final targetAddr = InternetAddress.tryParse(proxy.host) ?? proxy.host;
    final rawSocket = await RawSocket.connect(
      targetAddr,
      proxy.port,
      timeout: timeout,
    );

    // Direct Cloudflare Clean IP route: connect TCP to Clean IP:port, then
    // upgrade straight to TLS using the real BBBL Relay hostname as SNI.
    if (proxy.type == ProxyType.cfCleanIp) {
      try {
        if (!isSecure) {
          return (socket: rawSocket, reader: _RawSocketReader(rawSocket));
        }
        final secureRaw = await RawSecureSocket.secure(
          rawSocket,
          host: targetHost,
        ).timeout(timeout);
        final secureReader = _RawSocketReader(secureRaw);
        return (socket: secureRaw, reader: secureReader);
      } catch (_) {
        try {
          rawSocket.close();
        } catch (_) {}
        rethrow;
      }
    }

    final reader = _RawSocketReader(rawSocket);
    try {
      if (proxy.type == ProxyType.socks5) {
        await _socks5Tunnel(rawSocket, reader, proxy, targetHost, targetPort);
      } else {
        await _httpConnectTunnel(rawSocket, reader, proxy, targetHost, targetPort);
      }

      if (!isSecure) {
        return (socket: rawSocket, reader: reader);
      }

      // Hand off the active subscription directly to RawSecureSocket.secure
      // so the underlying TCP connection stays open during TLS handshake!
      final secureRaw = await RawSecureSocket.secure(
        rawSocket,
        subscription: reader.subscription,
        host: targetHost,
      ).timeout(timeout);
      final secureReader = _RawSocketReader(secureRaw);
      return (socket: secureRaw, reader: secureReader);
    } catch (e) {
      try {
        await reader.subscription.cancel();
      } catch (_) {}
      try {
        rawSocket.close();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<WebSocket> _connectWebSocketViaProxy(
    Uri targetUri,
    ProxyEntry proxy,
  ) async {
    final targetHost = targetUri.host;
    final isSecure = targetUri.scheme == 'wss' || targetUri.scheme == 'https';
    final targetPort = targetUri.hasPort ? targetUri.port : (isSecure ? 443 : 80);

    final tunnel = await _openTunneledRawSocket(
      proxy: proxy,
      targetHost: targetHost,
      targetPort: targetPort,
      isSecure: isSecure,
    );
    final transport = tunnel.socket;
    final wsReader = tunnel.reader;

    try {
      final keyBytes = List<int>.generate(16, (_) => _rng.nextInt(256));
      final wsKey = base64Encode(keyBytes);
      final reqPath =
          targetUri.hasQuery ? '${targetUri.path}?${targetUri.query}' : targetUri.path;
      final hostHeader = (targetPort == 80 || targetPort == 443)
          ? targetHost
          : '$targetHost:$targetPort';

      final upgradeReq = 'GET ${reqPath.isEmpty ? "/" : reqPath} HTTP/1.1\r\n'
          'Host: $hostHeader\r\n'
          'Upgrade: websocket\r\n'
          'Connection: Upgrade\r\n'
          'Sec-WebSocket-Key: $wsKey\r\n'
          'Sec-WebSocket-Version: 13\r\n'
          'Origin: https://$hostHeader\r\n'
          'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36\r\n'
          '\r\n';

      await _rawWriteAll(transport, utf8.encode(upgradeReq));

      final headerBytes = await wsReader
          .readUntil(const [13, 10, 13, 10])
          .timeout(const Duration(seconds: 10));
      final headerText = latin1.decode(headerBytes);
      if (!headerText.startsWith('HTTP/1.1 101') &&
          !headerText.startsWith('HTTP/1.0 101')) {
        final firstLine = headerText.split('\r\n').first;
        throw SocketException('WebSocket upgrade rejected via proxy: $firstLine');
      }

      // Transition reader into continuous Socket stream bridge WITHOUT cancelling!
      final bridge = _RawSocketBridge(transport, wsReader);
      return WebSocket.fromUpgradedSocket(bridge, serverSide: false);
    } catch (e) {
      try {
        await wsReader.subscription.cancel();
      } catch (_) {}
      try {
        transport.close();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<ProxyHttpResponse> _httpGetViaProxy(
    Uri targetUri,
    ProxyEntry proxy, {
    Map<String, String>? headers,
    required Duration timeout,
  }) async {
    final targetHost = targetUri.host;
    final isSecure = targetUri.scheme == 'https' || targetUri.scheme == 'wss';
    final targetPort = targetUri.hasPort ? targetUri.port : (isSecure ? 443 : 80);

    final tunnel = await _openTunneledRawSocket(
      proxy: proxy,
      targetHost: targetHost,
      targetPort: targetPort,
      isSecure: isSecure,
      timeout: timeout,
    );
    final transport = tunnel.socket;
    final reader = tunnel.reader;

    try {
      final reqPath =
          targetUri.hasQuery ? '${targetUri.path}?${targetUri.query}' : targetUri.path;
      final hostHeader = (targetPort == 80 || targetPort == 443)
          ? targetHost
          : '$targetHost:$targetPort';

      final reqBuf = StringBuffer(
        'GET ${reqPath.isEmpty ? "/" : reqPath} HTTP/1.1\r\n'
        'Host: $hostHeader\r\n'
        'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36\r\n'
        'Accept: */*\r\n'
        'Connection: close\r\n',
      );
      headers?.forEach((k, v) => reqBuf.write('$k: $v\r\n'));
      reqBuf.write('\r\n');

      await _rawWriteAll(transport, utf8.encode(reqBuf.toString()));

      final headerBytes =
          await reader.readUntil(const [13, 10, 13, 10]).timeout(timeout);
      final headerText = latin1.decode(headerBytes);
      final headerLines = headerText.split('\r\n');
      final statusLine = headerLines.isNotEmpty ? headerLines.first : '';
      final statusMatch = RegExp(r'HTTP/\d\.\d\s+(\d{3})').firstMatch(statusLine);
      final statusCode =
          statusMatch != null ? int.tryParse(statusMatch.group(1)!) ?? 0 : 0;

      int? contentLength;
      bool isChunked = false;
      for (final line in headerLines.skip(1)) {
        final idx = line.indexOf(':');
        if (idx <= 0) continue;
        final k = line.substring(0, idx).trim().toLowerCase();
        final v = line.substring(idx + 1).trim().toLowerCase();
        if (k == 'content-length') {
          contentLength = int.tryParse(v);
        } else if (k == 'transfer-encoding' && v.contains('chunked')) {
          isChunked = true;
        }
      }

      List<int> bodyBytes;
      if (isChunked) {
        bodyBytes = await _readChunkedBody(reader).timeout(timeout);
      } else if (contentLength != null && contentLength >= 0) {
        bodyBytes = contentLength == 0
            ? const <int>[]
            : await reader.readExact(contentLength).timeout(timeout);
      } else {
        bodyBytes = await reader.readToEnd().timeout(timeout);
      }

      return ProxyHttpResponse(
        statusCode: statusCode,
        body: utf8.decode(bodyBytes, allowMalformed: true),
        routeLabel: '${proxy.type.label} ${proxy.address}',
      );
    } finally {
      try {
        await reader.subscription.cancel();
      } catch (_) {}
      try {
        transport.close();
      } catch (_) {}
    }
  }

  static Future<List<int>> _readChunkedBody(_RawSocketReader reader) async {
    final out = <int>[];
    while (true) {
      final lineBytes = await reader.readUntil(const [13, 10]);
      final line = latin1
          .decode(lineBytes.sublist(0, lineBytes.length - 2))
          .split(';')
          .first
          .trim();
      final chunkLen = int.tryParse(line, radix: 16) ?? 0;
      if (chunkLen <= 0) break;
      out.addAll(await reader.readExact(chunkLen));
      await reader.readExact(2); // trailing CRLF
    }
    return out;
  }

  static Future<void> _rawWriteAll(RawSocket socket, List<int> data) async {
    var offset = 0;
    while (offset < data.length) {
      final written = socket.write(data, offset, data.length - offset);
      if (written > 0) {
        offset += written;
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
  }

  static Future<void> _socks5Tunnel(
    RawSocket socket,
    _RawSocketReader reader,
    ProxyEntry proxy,
    String targetHost,
    int targetPort,
  ) async {
    final hasAuth = proxy.username.isNotEmpty || proxy.password.isNotEmpty;
    await _rawWriteAll(
      socket,
      hasAuth ? const [0x05, 0x02, 0x00, 0x02] : const [0x05, 0x01, 0x00],
    );

    final greeting =
        await reader.readExact(2).timeout(const Duration(seconds: 8));
    if (greeting[0] != 0x05) {
      throw const SocketException('Invalid SOCKS5 proxy greeting');
    }
    if (greeting[1] == 0xFF) {
      throw const SocketException('SOCKS5 proxy rejected authentication methods');
    }

    if (greeting[1] == 0x02) {
      final userBytes = utf8.encode(proxy.username);
      final passBytes = utf8.encode(proxy.password);
      await _rawWriteAll(socket, [
        0x01,
        userBytes.length,
        ...userBytes,
        passBytes.length,
        ...passBytes,
      ]);
      final authResp =
          await reader.readExact(2).timeout(const Duration(seconds: 8));
      if (authResp[1] != 0x00) {
        throw const SocketException('SOCKS5 username/password auth failed');
      }
    }

    final hostBytes = utf8.encode(targetHost);
    await _rawWriteAll(socket, [
      0x05, // VER
      0x01, // CMD: CONNECT
      0x00, // RSV
      0x03, // ATYP: DOMAINNAME
      hostBytes.length,
      ...hostBytes,
      (targetPort >> 8) & 0xFF,
      targetPort & 0xFF,
    ]);

    final respHead =
        await reader.readExact(4).timeout(const Duration(seconds: 10));
    if (respHead[0] != 0x05 || respHead[1] != 0x00) {
      throw SocketException('SOCKS5 CONNECT failed (code ${respHead[1]})');
    }
    final atyp = respHead[3];
    if (atyp == 0x01) {
      await reader.readExact(4 + 2);
    } else if (atyp == 0x03) {
      final len = (await reader.readExact(1))[0];
      await reader.readExact(len + 2);
    } else if (atyp == 0x04) {
      await reader.readExact(16 + 2);
    }
  }

  static Future<void> _httpConnectTunnel(
    RawSocket socket,
    _RawSocketReader reader,
    ProxyEntry proxy,
    String targetHost,
    int targetPort,
  ) async {
    final buf = StringBuffer(
      'CONNECT $targetHost:$targetPort HTTP/1.1\r\n'
      'Host: $targetHost:$targetPort\r\n'
      'Proxy-Connection: Keep-Alive\r\n',
    );
    if (proxy.username.isNotEmpty || proxy.password.isNotEmpty) {
      final creds =
          base64Encode(utf8.encode('${proxy.username}:${proxy.password}'));
      buf.write('Proxy-Authorization: Basic $creds\r\n');
    }
    buf.write('\r\n');
    await _rawWriteAll(socket, utf8.encode(buf.toString()));

    final respBytes = await reader
        .readUntil(const [13, 10, 13, 10])
        .timeout(const Duration(seconds: 10));
    final respText = latin1.decode(respBytes);
    final firstLine = respText.split('\r\n').first;
    if (!firstLine.contains(' 200')) {
      throw SocketException('HTTP proxy CONNECT failed: $firstLine');
    }
  }
}

/// Incremental reader over a [RawSocket] whose [subscription] can be handed off
/// to [RawSecureSocket.secure] or switched to continuous passthrough mode.
class _RawSocketReader {
  _RawSocketReader(this._socket) {
    subscription = _socket.listen(
      _onEvent,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  final RawSocket _socket;
  late final StreamSubscription<RawSocketEvent> subscription;
  final List<int> _buffer = <int>[];
  Completer<void>? _waiter;
  Object? _error;
  bool _done = false;

  void Function(Uint8List chunk)? _passthroughData;
  void Function(Object error, StackTrace stackTrace)? _passthroughError;
  void Function()? _passthroughDone;
  void Function()? _onWriteReady;

  void _onEvent(RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      while (true) {
        final chunk = _socket.read();
        if (chunk == null || chunk.isEmpty) break;
        if (_passthroughData != null) {
          _passthroughData!(chunk);
        } else {
          _buffer.addAll(chunk);
          _notify();
        }
      }
    } else if (event == RawSocketEvent.write) {
      _onWriteReady?.call();
    } else if (event == RawSocketEvent.readClosed ||
        event == RawSocketEvent.closed) {
      _done = true;
      _notify();
      _passthroughDone?.call();
    }
  }

  void _onError(Object err, StackTrace st) {
    _error = err;
    _notify();
    _passthroughError?.call(err, st);
  }

  void _onDone() {
    _done = true;
    _notify();
    _passthroughDone?.call();
  }

  void _notify() {
    if (_waiter != null && !_waiter!.isCompleted) {
      _waiter!.complete();
    }
  }

  Future<void> _waitMore() async {
    if (_error != null) throw _error!;
    if (_done) {
      throw const SocketException('Proxy closed connection unexpectedly');
    }
    _waiter = Completer<void>();
    await _waiter!.future;
    if (_error != null) throw _error!;
  }

  Future<List<int>> readExact(int count) async {
    while (_buffer.length < count) {
      await _waitMore();
    }
    final out = _buffer.sublist(0, count);
    _buffer.removeRange(0, count);
    return out;
  }

  Future<List<int>> readUntil(List<int> delimiter) async {
    while (true) {
      final idx = _indexOf(_buffer, delimiter);
      if (idx >= 0) {
        final end = idx + delimiter.length;
        final out = _buffer.sublist(0, end);
        _buffer.removeRange(0, end);
        return out;
      }
      await _waitMore();
    }
  }

  Future<List<int>> readToEnd() async {
    while (!_done && _error == null) {
      _waiter = Completer<void>();
      await _waiter!.future;
    }
    if (_error != null && _buffer.isEmpty) throw _error!;
    final out = List<int>.from(_buffer);
    _buffer.clear();
    return out;
  }

  Uint8List attachPassthrough({
    required void Function(Uint8List chunk) onData,
    required void Function(Object error, StackTrace stackTrace) onError,
    required void Function() onDone,
    required void Function() onWriteReady,
  }) {
    _passthroughData = onData;
    _passthroughError = onError;
    _passthroughDone = onDone;
    _onWriteReady = onWriteReady;
    final leftover = Uint8List.fromList(_buffer);
    _buffer.clear();
    return leftover;
  }

  int _indexOf(List<int> haystack, List<int> needle) {
    if (haystack.length < needle.length) return -1;
    for (var i = 0; i <= haystack.length - needle.length; i++) {
      var match = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }
}

/// Adapts an already-upgraded [RawSocket]/[RawSecureSocket] + [_RawSocketReader]
/// into a standard [Socket] for [WebSocket.fromUpgradedSocket], without ever
/// cancelling the underlying socket subscription prematurely.
class _RawSocketBridge extends Stream<Uint8List> implements Socket {
  _RawSocketBridge(this._raw, this._reader) {
    _doneCompleter = Completer<void>();
    _streamCtrl = StreamController<Uint8List>(
      onCancel: () {
        close();
      },
    );

    final leftover = _reader.attachPassthrough(
      onData: (chunk) {
        if (!_streamCtrl.isClosed) _streamCtrl.add(chunk);
      },
      onError: (err, st) {
        if (!_streamCtrl.isClosed) _streamCtrl.addError(err, st);
      },
      onDone: () {
        if (!_streamCtrl.isClosed) _streamCtrl.close();
        if (!_doneCompleter.isCompleted) _doneCompleter.complete();
      },
      onWriteReady: _drainWriteQueue,
    );

    if (leftover.isNotEmpty) {
      _streamCtrl.add(leftover);
    }
  }

  final RawSocket _raw;
  final _RawSocketReader _reader;
  late final StreamController<Uint8List> _streamCtrl;
  late final Completer<void> _doneCompleter;
  final List<Uint8List> _writeQueue = <Uint8List>[];
  Encoding _encoding = utf8;
  bool _closed = false;

  void _drainWriteQueue() {
    while (_writeQueue.isNotEmpty && !_closed) {
      final front = _writeQueue.first;
      final written = _raw.write(front);
      if (written == front.length) {
        _writeQueue.removeAt(0);
      } else if (written > 0) {
        _writeQueue[0] = Uint8List.sublistView(front, written);
        _raw.writeEventsEnabled = true;
        return;
      } else {
        _raw.writeEventsEnabled = true;
        return;
      }
    }
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _streamCtrl.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void add(List<int> data) {
    if (_closed || data.isEmpty) return;
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    if (_writeQueue.isEmpty) {
      final written = _raw.write(bytes);
      if (written < bytes.length) {
        _writeQueue.add(Uint8List.sublistView(bytes, written));
        _raw.writeEventsEnabled = true;
      }
    } else {
      _writeQueue.add(bytes);
      _raw.writeEventsEnabled = true;
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    if (!_streamCtrl.isClosed) _streamCtrl.addError(error, stackTrace);
  }

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  InternetAddress get address => _raw.address;

  @override
  Future<dynamic> close() async {
    if (_closed) return;
    _closed = true;
    _writeQueue.clear();
    try {
      await _reader.subscription.cancel();
    } catch (_) {}
    try {
      await _raw.close();
    } catch (_) {}
    if (!_streamCtrl.isClosed) {
      await _streamCtrl.close();
    }
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }

  @override
  void destroy() {
    _closed = true;
    _writeQueue.clear();
    try {
      _reader.subscription.cancel();
    } catch (_) {}
    try {
      _raw.close();
    } catch (_) {}
    if (!_streamCtrl.isClosed) {
      _streamCtrl.close();
    }
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }

  @override
  Future<dynamic> get done => _doneCompleter.future;

  @override
  Encoding get encoding => _encoding;

  @override
  set encoding(Encoding value) => _encoding = value;

  @override
  Future<dynamic> flush() async {
    _drainWriteQueue();
  }

  @override
  Uint8List getRawOption(RawSocketOption option) => _raw.getRawOption(option);

  @override
  int get port => _raw.port;

  @override
  InternetAddress get remoteAddress => _raw.remoteAddress;

  @override
  int get remotePort => _raw.remotePort;

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _raw.setOption(option, enabled);

  @override
  void setRawOption(RawSocketOption option) => _raw.setRawOption(option);

  @override
  void write(Object? object) {
    final str = '$object';
    if (str.isNotEmpty) add(_encoding.encode(str));
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    final buf = StringBuffer();
    var first = true;
    for (final obj in objects) {
      if (!first && separator.isNotEmpty) buf.write(separator);
      buf.write(obj);
      first = false;
    }
    write(buf.toString());
  }

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) => write('$object\n');
}
