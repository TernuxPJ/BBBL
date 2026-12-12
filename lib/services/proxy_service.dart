import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import '../core/models/proxy_config.dart';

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

/// Pure Dart native proxy tunnel & latency engine for BBBL.
/// Supports:
/// - Direct WebSocket
/// - Windows System Proxy (auto-read from registry / environment)
/// - Custom SOCKS5 (RFC 1928 + RFC 1929 auth) full WSS/WS tunneling
/// - Custom HTTP / WEB CONNECT full WSS/WS tunneling
/// - MTProto proxy reachability & Telegram link compatibility + Auto-Switch failover
class ProxyService {
  ProxyService._();

  static final Random _rng = Random.secure();

  /// Opens a `dart:io` [WebSocket] using the configured [ProxySettings].
  static Future<WebSocket> connectWebSocket(
    Uri uri,
    ProxySettings settings, {
    void Function(ProxyEntry used)? onProxySelected,
  }) async {
    if (settings.mode == ProxyMode.disabled) {
      return WebSocket.connect(uri.toString()).timeout(const Duration(seconds: 12));
    }

    if (settings.mode == ProxyMode.system) {
      final sysProxy = await _detectSystemProxy();
      if (sysProxy != null) {
        return _connectViaProxy(uri, sysProxy);
      }
      return WebSocket.connect(uri.toString()).timeout(const Duration(seconds: 12));
    }

    // Custom proxy mode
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

    if (candidates.isEmpty) {
      return WebSocket.connect(uri.toString()).timeout(const Duration(seconds: 12));
    }

    Object? lastError;
    for (final proxy in candidates) {
      if (!proxy.supportsWssTunnel) {
        // MTProto relays speak Telegram MTProto framing rather than HTTP/WSS CONNECT.
        // Verify reachability for status feedback, then continue to next tunnel if autoSwitch is on.
        lastError = StateError(
          'MTProto (${proxy.address}) only forwards Telegram DC traffic. '
          'Select a SOCKS5/HTTP proxy or enable Auto-switch to tunnel BBBL WSS.',
        );
        if (settings.autoSwitch) continue;
        throw lastError;
      }
      try {
        final ws = await _connectViaProxy(uri, proxy);
        onProxySelected?.call(proxy);
        return ws;
      } catch (e) {
        lastError = e;
        if (!settings.autoSwitch) rethrow;
      }
    }
    throw lastError ?? StateError('All configured proxies failed to connect.');
  }

  /// Checks live proxy reachability & handshake latency (ms).
  static Future<ProxyCheckResult> checkProxy(ProxyEntry proxy) async {
    final sw = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(
        proxy.host,
        proxy.port,
        timeout: const Duration(seconds: 5),
      );
      if (proxy.type == ProxyType.socks5) {
        final reader = _SocketReader(socket);
        final hasAuth = proxy.username.isNotEmpty || proxy.password.isNotEmpty;
        socket.add(hasAuth ? [0x05, 0x02, 0x00, 0x02] : [0x05, 0x01, 0x00]);
        await socket.flush();
        final resp = await reader.readExact(2).timeout(const Duration(seconds: 4));
        if (resp[0] != 0x05 || resp[1] == 0xFF) {
          return const ProxyCheckResult(online: false, detail: 'SOCKS5 rejected');
        }
      }
      sw.stop();
      return ProxyCheckResult(
        online: true,
        latencyMs: sw.elapsedMilliseconds.clamp(1, 9999),
        detail: proxy.type == ProxyType.mtproto ? 'MTProto reachable' : 'online',
      );
    } catch (_) {
      return const ProxyCheckResult(online: false, detail: 'unavailable');
    } finally {
      try {
        await socket?.close();
      } catch (_) {}
    }
  }

  /// Creates an [HttpClient] configured with the active HTTP/system proxy (if applicable).
  static HttpClient createHttpClient(ProxySettings settings) {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 12);
    if (settings.mode == ProxyMode.custom) {
      final p = settings.activeProxy;
      if (p != null && (p.type == ProxyType.http || p.type == ProxyType.web)) {
        client.findProxy = (_) => 'PROXY ${p.host}:${p.port}';
        if (p.username.isNotEmpty) {
          client.addProxyCredentials(
            p.host,
            p.port,
            '',
            HttpClientBasicCredentials(p.username, p.password),
          );
        }
      }
    }
    return client;
  }

  static Future<ProxyEntry?> _detectSystemProxy() async {
    // 1. Check standard environment variables first
    for (final key in const ['ALL_PROXY', 'HTTPS_PROXY', 'HTTP_PROXY', 'all_proxy', 'https_proxy', 'http_proxy']) {
      final val = Platform.environment[key];
      if (val != null && val.trim().isNotEmpty) {
        final parsed = ProxyEntry.tryParseLink(val.trim());
        if (parsed != null) return parsed;
      }
    }

    // 2. On Windows, read HKCU Internet Settings ProxyServer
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
        final match = RegExp(r'ProxyServer\s+REG_SZ\s+(.+)').firstMatch(srvRes.stdout.toString());
        if (match == null) return null;
        var raw = match.group(1)!.trim();
        if (raw.contains('=')) {
          // Format like "http=127.0.0.1:7890;https=127.0.0.1:7890;socks=127.0.0.1:7891"
          for (final seg in raw.split(';')) {
            final kv = seg.split('=');
            if (kv.length == 2) {
              final k = kv[0].trim().toLowerCase();
              if (k == 'socks' || k == 'https' || k == 'http') {
                final prefix = k == 'socks' ? 'socks5://' : 'http://';
                final parsed = ProxyEntry.tryParseLink('$prefix${kv[1].trim()}');
                if (parsed != null) return parsed;
              }
            }
          }
        } else {
          final parsed = ProxyEntry.tryParseLink(raw.contains('://') ? raw : 'http://$raw');
          if (parsed != null) return parsed;
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<WebSocket> _connectViaProxy(Uri targetUri, ProxyEntry proxy) async {
    final targetHost = targetUri.host;
    final isSecure = targetUri.scheme == 'wss' || targetUri.scheme == 'https';
    final targetPort = targetUri.hasPort ? targetUri.port : (isSecure ? 443 : 80);

    final rawSocket = await Socket.connect(
      proxy.host,
      proxy.port,
      timeout: const Duration(seconds: 10),
    );

    final reader = _SocketReader(rawSocket);
    try {
      if (proxy.type == ProxyType.socks5) {
        await _socks5Tunnel(rawSocket, reader, proxy, targetHost, targetPort);
      } else {
        await _httpConnectTunnel(rawSocket, reader, proxy, targetHost, targetPort);
      }

      // Detach our helper subscription before upgrading to TLS / WebSocket
      await reader.detach();

      Socket transport = rawSocket;
      if (isSecure) {
        transport = await SecureSocket.secure(
          rawSocket,
          host: targetHost,
        ).timeout(const Duration(seconds: 10));
      }

      // Perform RFC 6455 WebSocket HTTP/1.1 Upgrade over the tunneled socket
      final keyBytes = List<int>.generate(16, (_) => _rng.nextInt(256));
      final wsKey = base64Encode(keyBytes);
      final reqPath = targetUri.hasQuery ? '${targetUri.path}?${targetUri.query}' : targetUri.path;
      final hostHeader = (targetPort == 80 || targetPort == 443)
          ? targetHost
          : '$targetHost:$targetPort';

      final upgradeReq = 'GET ${reqPath.isEmpty ? "/" : reqPath} HTTP/1.1\r\n'
          'Host: $hostHeader\r\n'
          'Upgrade: websocket\r\n'
          'Connection: Upgrade\r\n'
          'Sec-WebSocket-Key: $wsKey\r\n'
          'Sec-WebSocket-Version: 13\r\n'
          'User-Agent: BBBL-Desktop\r\n'
          '\r\n';

      transport.add(utf8.encode(upgradeReq));
      await transport.flush();

      final wsReader = _SocketReader(transport);
      final headerBytes = await wsReader.readUntil(const [13, 10, 13, 10]).timeout(
            const Duration(seconds: 10),
          );
      final headerText = latin1.decode(headerBytes);
      if (!headerText.startsWith('HTTP/1.1 101') && !headerText.startsWith('HTTP/1.0 101')) {
        final firstLine = headerText.split('\r\n').first;
        throw SocketException('WebSocket upgrade rejected via proxy: $firstLine');
      }

      final leftover = await wsReader.detachAndReturnBuffer();
      if (leftover.isEmpty) {
        return WebSocket.fromUpgradedSocket(transport, serverSide: false);
      }
      // If server pipelined initial WS frames right after 101 headers, wrap stream with leftover
      return WebSocket.fromUpgradedSocket(
        _PrefixedSocket(transport, leftover),
        serverSide: false,
      );
    } catch (e) {
      try {
        await reader.detach();
      } catch (_) {}
      try {
        rawSocket.destroy();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<void> _socks5Tunnel(
    Socket socket,
    _SocketReader reader,
    ProxyEntry proxy,
    String targetHost,
    int targetPort,
  ) async {
    final hasAuth = proxy.username.isNotEmpty || proxy.password.isNotEmpty;
    socket.add(hasAuth ? [0x05, 0x02, 0x00, 0x02] : [0x05, 0x01, 0x00]);
    await socket.flush();

    final greeting = await reader.readExact(2).timeout(const Duration(seconds: 8));
    if (greeting[0] != 0x05) {
      throw const SocketException('Invalid SOCKS5 proxy greeting');
    }
    if (greeting[1] == 0xFF) {
      throw const SocketException('SOCKS5 proxy rejected authentication methods');
    }

    if (greeting[1] == 0x02) {
      final userBytes = utf8.encode(proxy.username);
      final passBytes = utf8.encode(proxy.password);
      socket.add([
        0x01,
        userBytes.length,
        ...userBytes,
        passBytes.length,
        ...passBytes,
      ]);
      await socket.flush();
      final authResp = await reader.readExact(2).timeout(const Duration(seconds: 8));
      if (authResp[1] != 0x00) {
        throw const SocketException('SOCKS5 username/password authentication failed');
      }
    }

    final hostBytes = utf8.encode(targetHost);
    socket.add([
      0x05, // VER
      0x01, // CMD: CONNECT
      0x00, // RSV
      0x03, // ATYP: DOMAINNAME
      hostBytes.length,
      ...hostBytes,
      (targetPort >> 8) & 0xFF,
      targetPort & 0xFF,
    ]);
    await socket.flush();

    final respHead = await reader.readExact(4).timeout(const Duration(seconds: 10));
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
    Socket socket,
    _SocketReader reader,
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
      final creds = base64Encode(utf8.encode('${proxy.username}:${proxy.password}'));
      buf.write('Proxy-Authorization: Basic $creds\r\n');
    }
    buf.write('\r\n');
    socket.add(utf8.encode(buf.toString()));
    await socket.flush();

    final respBytes = await reader.readUntil(const [13, 10, 13, 10]).timeout(
          const Duration(seconds: 10),
        );
    final respText = latin1.decode(respBytes);
    final firstLine = respText.split('\r\n').first;
    if (!firstLine.contains(' 200')) {
      throw SocketException('HTTP proxy CONNECT failed: $firstLine');
    }
  }
}

/// Buffered incremental reader over a single-subscription [Socket].
class _SocketReader {
  _SocketReader(Socket socket) {
    _sub = socket.listen(
      (chunk) {
        _buffer.addAll(chunk);
        _notify();
      },
      onError: (Object err) {
        _error = err;
        _notify();
      },
      onDone: () {
        _done = true;
        _notify();
      },
      cancelOnError: false,
    );
  }

  late final StreamSubscription<Uint8List> _sub;
  final List<int> _buffer = <int>[];
  Completer<void>? _waiter;
  Object? _error;
  bool _done = false;
  bool _detached = false;

  void _notify() {
    if (_waiter != null && !_waiter!.isCompleted) {
      _waiter!.complete();
    }
  }

  Future<void> _waitMore() async {
    if (_error != null) throw _error!;
    if (_done) throw const SocketException('Proxy closed connection unexpectedly');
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

  Future<void> detach() async {
    if (_detached) return;
    _detached = true;
    await _sub.cancel();
  }

  Future<Uint8List> detachAndReturnBuffer() async {
    await detach();
    final out = Uint8List.fromList(_buffer);
    _buffer.clear();
    return out;
  }
}

/// Wraps a [Socket] prepending any already-buffered bytes after HTTP 101 headers.
class _PrefixedSocket extends Stream<Uint8List> implements Socket {
  _PrefixedSocket(this._inner, this._prefix);

  final Socket _inner;
  final Uint8List _prefix;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final controller = StreamController<Uint8List>();
    controller.add(_prefix);
    final sub = _inner.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
      cancelOnError: cancelOnError,
    );
    controller.onCancel = sub.cancel;
    return controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void add(List<int> data) => _inner.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) => _inner.addError(error, stackTrace);
  @override
  Future<dynamic> addStream(Stream<List<int>> stream) => _inner.addStream(stream);
  @override
  InternetAddress get address => _inner.address;
  @override
  Future<dynamic> close() => _inner.close();
  @override
  void destroy() => _inner.destroy();
  @override
  Future<dynamic> get done => _inner.done;
  @override
  Encoding get encoding => _inner.encoding;
  @override
  set encoding(Encoding value) => _inner.encoding = value;
  @override
  Future<dynamic> flush() => _inner.flush();
  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);
  @override
  int get port => _inner.port;
  @override
  InternetAddress get remoteAddress => _inner.remoteAddress;
  @override
  int get remotePort => _inner.remotePort;
  @override
  bool setOption(SocketOption option, bool enabled) => _inner.setOption(option, enabled);
  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);
  @override
  void write(Object? object) => _inner.write(object);
  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) => _inner.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
}
