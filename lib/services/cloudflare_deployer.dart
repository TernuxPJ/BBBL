import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/models/storage_stats.dart';
import 'ws_service.dart';

class CloudflareDeployResult {
  const CloudflareDeployResult({
    required this.success,
    required this.message,
    this.wssUrl,
    this.httpBaseUrl,
    this.accountId,
    this.subdomain,
    this.logs = const [],
  });

  final bool success;
  final String message;
  final String? wssUrl;
  final String? httpBaseUrl;
  final String? accountId;
  final String? subdomain;
  final List<String> logs;
}

class RelayConnectionTestResult {
  const RelayConnectionTestResult({
    required this.success,
    required this.summary,
    this.httpOk = false,
    this.wsOk = false,
    this.rttMs,
    this.storageStats,
  });

  final bool success;
  final String summary;
  final bool httpOk;
  final bool wsOk;
  final int? rttMs;
  final StorageStats? storageStats;
}

/// Pure-Dart Cloudflare Workers + SQLite Durable Objects deployer & connection tester.
/// Uses the bundled `assets/relay/worker.js` and `assets/relay/room_do.js` directly —
/// zero Python, Node, or Wrangler CLI required on the user's machine.
class CloudflareDeployer {
  static const String _apiBase = 'https://api.cloudflare.com/client/v4';

  /// Deploys the BBBL SQLite Durable Objects relay using only a Cloudflare API Token.
  Future<CloudflareDeployResult> deployRelay({
    required String apiToken,
    required String workerName,
    void Function(String step)? onProgress,
  }) async {
    final token = apiToken.trim();
    final safeName = workerName
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    final logs = <String>[];

    void log(String msg) {
      logs.add(msg);
      onProgress?.call(msg);
    }

    if (token.isEmpty) {
      return const CloudflareDeployResult(
        success: false,
        message: 'Please paste a Cloudflare API Token first.',
      );
    }
    if (safeName.isEmpty) {
      return const CloudflareDeployResult(
        success: false,
        message: 'Worker name must contain letters or numbers (e.g. bbbl-relay).',
      );
    }

    final headers = <String, String>{
      'Authorization': 'Bearer $token',
    };

    try {
      log('1/5 Loading bundled Worker & SQLite Durable Object scripts...');
      final workerSource = await rootBundle.loadString('assets/relay/worker.js');
      final roomDoSource = await rootBundle.loadString('assets/relay/room_do.js');

      log('2/5 Detecting Cloudflare Account ID...');
      final accRes = await http
          .get(Uri.parse('$_apiBase/accounts?per_page=10'), headers: headers)
          .timeout(const Duration(seconds: 20));
      final accJson = _safeJson(accRes.body);
      if (accRes.statusCode != 200 || accJson['success'] != true) {
        return CloudflareDeployResult(
          success: false,
          message: _extractCfError(accJson, 'Invalid API Token or missing Account Read permission.'),
          logs: logs,
        );
      }

      final accounts = (accJson['result'] as List<dynamic>?) ?? const [];
      if (accounts.isEmpty) {
        return CloudflareDeployResult(
          success: false,
          message: 'No Cloudflare accounts found for this API Token.',
          logs: logs,
        );
      }
      final accountId = (accounts.first as Map<String, dynamic>)['id'].toString();
      log('    Account ID detected: ${accountId.substring(0, 8)}...');

      log('3/5 Fetching workers.dev subdomain...');
      final subRes = await http
          .get(
            Uri.parse('$_apiBase/accounts/$accountId/workers/subdomain'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 15));
      final subJson = _safeJson(subRes.body);
      var subdomain = (subJson['result'] is Map<String, dynamic>)
          ? (subJson['result']['subdomain'] ?? '').toString()
          : '';
      if (subdomain.isEmpty) {
        return CloudflareDeployResult(
          success: false,
          message:
              'No workers.dev subdomain configured on this Cloudflare account. Visit Cloudflare Dashboard -> Workers & Pages once to claim your free *.workers.dev subdomain.',
          accountId: accountId,
          logs: logs,
        );
      }
      log('    Subdomain: $subdomain.workers.dev');

      // Check whether the worker already exists (to decide whether to include v1 migration)
      final existingRes = await http
          .get(
            Uri.parse('$_apiBase/accounts/$accountId/workers/scripts/$safeName'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 15));
      final workerExists = existingRes.statusCode == 200;

      log('4/5 Uploading ESM Worker + BbblRoom SQLite Durable Object...');
      final metadata = <String, dynamic>{
        'main_module': 'worker.js',
        'compatibility_date': '2025-02-01',
        'bindings': [
          {
            'type': 'durable_object_namespace',
            'name': 'BBBL_ROOM',
            'class_name': 'BbblRoom',
          },
        ],
        if (!workerExists)
          'migrations': {
            'new_tag': 'v1',
            'new_sqlite_classes': ['BbblRoom'],
          },
      };

      Future<http.Response> uploadWorker(Map<String, dynamic> meta) async {
        final req = http.MultipartRequest(
          'PUT',
          Uri.parse('$_apiBase/accounts/$accountId/workers/scripts/$safeName'),
        );
        req.headers.addAll(headers);
        req.files.add(
          http.MultipartFile.fromString(
            'metadata',
            jsonEncode(meta),
            contentType: MediaType('application', 'json'),
          ),
        );
        req.files.add(
          http.MultipartFile.fromString(
            'worker.js',
            workerSource,
            filename: 'worker.js',
            contentType: MediaType('application', 'javascript+module'),
          ),
        );
        req.files.add(
          http.MultipartFile.fromString(
            'room_do.js',
            roomDoSource,
            filename: 'room_do.js',
            contentType: MediaType('application', 'javascript+module'),
          ),
        );
        final streamed = await req.send().timeout(const Duration(seconds: 30));
        return http.Response.fromStream(streamed);
      }

      var uploadRes = await uploadWorker(metadata);
      var uploadJson = _safeJson(uploadRes.body);

      // If migration tag already applied, retry without migrations block
      if ((uploadRes.statusCode < 200 || uploadRes.statusCode >= 300) &&
          metadata.containsKey('migrations')) {
        final errText = _extractCfError(uploadJson, '');
        if (errText.toLowerCase().contains('migration') ||
            errText.toLowerCase().contains('already')) {
          log('    Migration v1 already applied; updating Worker modules...');
          final retryMeta = Map<String, dynamic>.from(metadata)..remove('migrations');
          uploadRes = await uploadWorker(retryMeta);
          uploadJson = _safeJson(uploadRes.body);
        }
      }

      if (uploadRes.statusCode < 200 ||
          uploadRes.statusCode >= 300 ||
          uploadJson['success'] != true) {
        return CloudflareDeployResult(
          success: false,
          message: _extractCfError(
            uploadJson,
            'Worker upload failed (HTTP ${uploadRes.statusCode}). Ensure token has "Workers Scripts: Edit" permission.',
          ),
          accountId: accountId,
          subdomain: subdomain,
          logs: logs,
        );
      }

      log('5/5 Enabling public workers.dev route...');
      await http
          .post(
            Uri.parse(
              '$_apiBase/accounts/$accountId/workers/scripts/$safeName/subdomain',
            ),
            headers: {
              ...headers,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'enabled': true}),
          )
          .timeout(const Duration(seconds: 15));

      final httpBase = 'https://$safeName.$subdomain.workers.dev';
      final wssUrl = 'wss://$safeName.$subdomain.workers.dev/ws';
      log('Deployed successfully! Relay URL: $wssUrl');

      return CloudflareDeployResult(
        success: true,
        message: 'BBBL SQLite Relay deployed and live!',
        wssUrl: wssUrl,
        httpBaseUrl: httpBase,
        accountId: accountId,
        subdomain: subdomain,
        logs: logs,
      );
    } catch (e) {
      return CloudflareDeployResult(
        success: false,
        message: 'Deployment failed: $e',
        logs: logs,
      );
    }
  }

  /// Tests an existing Relay URL by verifying:
  /// 1) HTTP GET /health
  /// 2) HTTP GET /stats?room=CODE (SQLite DB telemetry)
  /// 3) Live WebSocket handshake + heartbeat RTT in milliseconds.
  Future<RelayConnectionTestResult> testConnection({
    required String relayUrl,
    required String roomCode,
  }) async {
    final wsUri = WsService.buildWebSocketUri(relayUrl, roomCode);
    if (wsUri == null) {
      return const RelayConnectionTestResult(
        success: false,
        summary: 'Invalid Relay URL format.',
      );
    }

    final httpScheme = wsUri.scheme == 'wss' ? 'https' : 'http';
    final healthUri = wsUri.replace(
      scheme: httpScheme,
      path: '/health',
      queryParameters: const {},
    );
    final statsUri = wsUri.replace(
      scheme: httpScheme,
      path: '/stats',
      queryParameters: {'room': roomCode.trim().toUpperCase()},
    );

    bool httpOk = false;
    StorageStats? stats;

    try {
      final healthRes = await http.get(healthUri).timeout(const Duration(seconds: 10));
      final healthJson = _safeJson(healthRes.body);
      httpOk = healthRes.statusCode == 200 && healthJson['ok'] == true;
      if (!httpOk) {
        return RelayConnectionTestResult(
          success: false,
          summary: 'Health check failed (HTTP ${healthRes.statusCode}).',
          httpOk: false,
        );
      }

      final statsRes = await http.get(statsUri).timeout(const Duration(seconds: 10));
      final statsJson = _safeJson(statsRes.body);
      if (statsRes.statusCode == 200 && statsJson['storage_stats'] is Map<String, dynamic>) {
        stats = StorageStats.fromJson(statsJson['storage_stats'] as Map<String, dynamic>);
      }
    } catch (e) {
      return RelayConnectionTestResult(
        success: false,
        summary: 'HTTP health check unreachable: $e',
      );
    }

    // Live WebSocket handshake + heartbeat RTT
    final sw = Stopwatch()..start();
    WebSocketChannel? channel;
    try {
      channel = WebSocketChannel.connect(wsUri);
      await channel.ready.timeout(const Duration(seconds: 10));

      final ackCompleter = Completer<int>();
      final sub = channel.stream.listen((raw) {
        if (raw is String && raw.contains('heartbeat_ack') && !ackCompleter.isCompleted) {
          ackCompleter.complete(sw.elapsedMilliseconds);
        }
      });

      channel.sink.add(jsonEncode({'type': 'heartbeat'}));
      final rtt = await ackCompleter.future.timeout(const Duration(seconds: 8));
      await sub.cancel();
      await channel.sink.close();

      return RelayConnectionTestResult(
        success: true,
        summary: 'Connected • HTTP OK • WebSocket RTT ${rtt}ms',
        httpOk: true,
        wsOk: true,
        rttMs: rtt,
        storageStats: stats,
      );
    } catch (e) {
      try {
        await channel?.sink.close();
      } catch (_) {}
      return RelayConnectionTestResult(
        success: false,
        summary: 'HTTP OK, but WebSocket handshake failed: $e',
        httpOk: httpOk,
        wsOk: false,
        storageStats: stats,
      );
    }
  }

  /// Fetches live SQLite storage telemetry via HTTP GET /stats?room=CODE.
  Future<StorageStats?> fetchRoomStats({
    required String relayUrl,
    required String roomCode,
  }) async {
    final wsUri = WsService.buildWebSocketUri(relayUrl, roomCode);
    if (wsUri == null) return null;
    final statsUri = wsUri.replace(
      scheme: wsUri.scheme == 'wss' ? 'https' : 'http',
      path: '/stats',
      queryParameters: {'room': roomCode.trim().toUpperCase()},
    );
    try {
      final res = await http.get(statsUri).timeout(const Duration(seconds: 8));
      final json = _safeJson(res.body);
      if (res.statusCode == 200 && json['storage_stats'] is Map<String, dynamic>) {
        return StorageStats.fromJson(json['storage_stats'] as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  static Map<String, dynamic> _safeJson(String body) {
    try {
      final parsed = jsonDecode(body);
      return parsed is Map<String, dynamic> ? parsed : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static String _extractCfError(Map<String, dynamic> json, String fallback) {
    final errors = json['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      if (first is Map && first['message'] != null) {
        return first['message'].toString();
      }
    }
    return fallback;
  }
}
