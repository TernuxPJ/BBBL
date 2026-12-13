import 'dart:convert';
import 'package:uuid/uuid.dart';

enum ProxyMode {
  disabled('disabled'),
  system('system'),
  custom('custom');

  const ProxyMode(this.wire);
  final String wire;

  static ProxyMode fromWire(String? raw) {
    switch (raw) {
      case 'system':
        return ProxyMode.system;
      case 'custom':
        return ProxyMode.custom;
      default:
        return ProxyMode.disabled;
    }
  }
}

enum ProxyType {
  mtproto('mtproto', 'MTPROTO'),
  socks5('socks5', 'SOCKS5'),
  http('http', 'HTTP'),
  web('web', 'WEB');

  const ProxyType(this.wire, this.label);
  final String wire;
  final String label;

  static ProxyType fromWire(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'mtproto':
        return ProxyType.mtproto;
      case 'http':
      case 'https':
        return ProxyType.http;
      case 'web':
        return ProxyType.web;
      default:
        return ProxyType.socks5;
    }
  }
}

class ProxyEntry {
  const ProxyEntry({
    required this.id,
    required this.type,
    required this.host,
    required this.port,
    this.username = '',
    this.password = '',
    this.secret = '',
  });

  final String id;
  final ProxyType type;
  final String host;
  final int port;
  final String username;
  final String password;
  final String secret;

  String get address => '$host:$port';
  String get typeLabel => type.label;

  bool get supportsWssTunnel =>
      type == ProxyType.socks5 || type == ProxyType.http || type == ProxyType.web;

  ProxyEntry copyWith({
    String? id,
    ProxyType? type,
    String? host,
    int? port,
    String? username,
    String? password,
    String? secret,
  }) {
    return ProxyEntry(
      id: id ?? this.id,
      type: type ?? this.type,
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      password: password ?? this.password,
      secret: secret ?? this.secret,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.wire,
        'host': host,
        'port': port,
        'username': username,
        'password': password,
        'secret': secret,
      };

  factory ProxyEntry.fromJson(Map<String, dynamic> json) {
    return ProxyEntry(
      id: (json['id'] ?? const Uuid().v4()).toString(),
      type: ProxyType.fromWire(json['type']?.toString()),
      host: (json['host'] ?? '').toString().trim(),
      port: (json['port'] is num)
          ? (json['port'] as num).toInt()
          : (int.tryParse((json['port'] ?? '').toString()) ?? 1080),
      username: (json['username'] ?? '').toString(),
      password: (json['password'] ?? '').toString(),
      secret: (json['secret'] ?? '').toString(),
    );
  }

  String toShareLink() {
    switch (type) {
      case ProxyType.mtproto:
        return 'https://t.me/proxy?server=${Uri.encodeComponent(host)}&port=$port&secret=${Uri.encodeComponent(secret)}';
      case ProxyType.socks5:
        final buf = StringBuffer(
          'https://t.me/socks?server=${Uri.encodeComponent(host)}&port=$port',
        );
        if (username.isNotEmpty) buf.write('&user=${Uri.encodeComponent(username)}');
        if (password.isNotEmpty) buf.write('&pass=${Uri.encodeComponent(password)}');
        return buf.toString();
      case ProxyType.http:
      case ProxyType.web:
        final auth = username.isNotEmpty
            ? '${Uri.encodeComponent(username)}:${Uri.encodeComponent(password)}@'
            : '';
        return 'http://$auth$host:$port';
    }
  }

  /// Parses `tg://proxy?...`, `https://t.me/proxy?...`, `tg://socks?...`,
  /// `socks5://user:pass@host:port`, `http://user:pass@host:port`, or `host:port`.
  static ProxyEntry? tryParseLink(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri != null && (uri.scheme == 'tg' || uri.host.endsWith('t.me') || uri.host.endsWith('telegram.me'))) {
      final server = (uri.queryParameters['server'] ?? '').trim();
      final port = int.tryParse((uri.queryParameters['port'] ?? '').trim());
      if (server.isEmpty || port == null || port <= 0 || port > 65535) return null;
      final isSocks = uri.host == 'socks' || uri.path.contains('socks');
      if (isSocks) {
        return ProxyEntry(
          id: const Uuid().v4(),
          type: ProxyType.socks5,
          host: server,
          port: port,
          username: uri.queryParameters['user'] ?? '',
          password: uri.queryParameters['pass'] ?? '',
        );
      }
      return ProxyEntry(
        id: const Uuid().v4(),
        type: ProxyType.mtproto,
        host: server,
        port: port,
        secret: uri.queryParameters['secret'] ?? '',
      );
    }

    if (uri != null && (uri.scheme == 'socks5' || uri.scheme == 'socks' || uri.scheme == 'http' || uri.scheme == 'https')) {
      if (uri.host.isEmpty) return null;
      final port = uri.hasPort ? uri.port : (uri.scheme.startsWith('socks') ? 1080 : 8080);
      var user = '';
      var pass = '';
      if (uri.userInfo.isNotEmpty) {
        final idx = uri.userInfo.indexOf(':');
        if (idx >= 0) {
          user = Uri.decodeComponent(uri.userInfo.substring(0, idx));
          pass = Uri.decodeComponent(uri.userInfo.substring(idx + 1));
        } else {
          user = Uri.decodeComponent(uri.userInfo);
        }
      }
      return ProxyEntry(
        id: const Uuid().v4(),
        type: uri.scheme.startsWith('socks') ? ProxyType.socks5 : ProxyType.http,
        host: uri.host,
        port: port,
        username: user,
        password: pass,
      );
    }

    // Plain host:port fallback (defaults to SOCKS5)
    final parts = trimmed.split(':');
    if (parts.length == 2) {
      final host = parts[0].trim();
      final port = int.tryParse(parts[1].trim());
      if (host.isNotEmpty && port != null && port > 0 && port <= 65535) {
        return ProxyEntry(
          id: const Uuid().v4(),
          type: ProxyType.socks5,
          host: host,
          port: port,
        );
      }
    }
    return null;
  }
}

class ProxySettings {
  const ProxySettings({
    this.tryIpv6 = false,
    this.mode = ProxyMode.disabled,
    this.autoSwitch = true,
    this.activeProxyId,
    this.proxies = const <ProxyEntry>[],
  });

  final bool tryIpv6;
  final ProxyMode mode;
  final bool autoSwitch;
  final String? activeProxyId;
  final List<ProxyEntry> proxies;

  ProxyEntry? get activeProxy {
    if (proxies.isEmpty) return null;
    if (activeProxyId != null) {
      for (final p in proxies) {
        if (p.id == activeProxyId) return p;
      }
    }
    return proxies.first;
  }

  bool get isEnabled => mode != ProxyMode.disabled;

  ProxySettings copyWith({
    bool? tryIpv6,
    ProxyMode? mode,
    bool? autoSwitch,
    String? activeProxyId,
    bool clearActiveProxyId = false,
    List<ProxyEntry>? proxies,
  }) {
    return ProxySettings(
      tryIpv6: tryIpv6 ?? this.tryIpv6,
      mode: mode ?? this.mode,
      autoSwitch: autoSwitch ?? this.autoSwitch,
      activeProxyId: clearActiveProxyId ? null : (activeProxyId ?? this.activeProxyId),
      proxies: proxies ?? this.proxies,
    );
  }

  String toJsonString() {
    return jsonEncode({
      'try_ipv6': tryIpv6,
      'mode': mode.wire,
      'auto_switch': autoSwitch,
      'active_proxy_id': activeProxyId,
      'proxies': proxies.map((p) => p.toJson()).toList(),
    });
  }

  static ProxySettings fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const ProxySettings();
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return const ProxySettings();
      final listRaw = (map['proxies'] as List<dynamic>?) ?? const [];
      final proxies = listRaw
          .whereType<Map<String, dynamic>>()
          .map(ProxyEntry.fromJson)
          .where((p) => p.host.isNotEmpty)
          .toList();
      return ProxySettings(
        tryIpv6: map['try_ipv6'] == true,
        mode: ProxyMode.fromWire(map['mode']?.toString()),
        autoSwitch: map['auto_switch'] != false,
        activeProxyId: map['active_proxy_id']?.toString(),
        proxies: proxies,
      );
    } catch (_) {
      return const ProxySettings();
    }
  }
}
