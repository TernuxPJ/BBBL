import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http_parser/http_parser.dart' show MediaType;
import '../core/constants/app_version.dart';
import '../core/models/proxy_config.dart';
import '../core/models/storage_stats.dart';
import 'proxy_service.dart';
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

class CloudflareWorkerInfo {
  const CloudflareWorkerInfo({
    required this.name,
    required this.wssUrl,
    this.modifiedOn,
    this.isActiveRelay = false,
  });

  final String name;
  final String wssUrl;
  final DateTime? modifiedOn;
  final bool isActiveRelay;
}

class CloudflareAccountWorkersResult {
  const CloudflareAccountWorkersResult({
    required this.success,
    required this.message,
    this.accountName = '',
    this.subdomain = '',
    this.workers = const [],
  });

  final bool success;
  final String message;
  final String accountName;
  final String subdomain;
  final List<CloudflareWorkerInfo> workers;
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
/// Routes health checks, stats, WebSocket tests, and deploys through [ProxySettings].
class CloudflareDeployer {
  static const String _apiBase = 'https://api.cloudflare.com/client/v4';

  /// Deploys or redeploys the BBBL SQLite Durable Objects relay using only a Cloudflare API Token.
  Future<CloudflareDeployResult> deployRelay({
    required String apiToken,
    required String workerName,
    ProxySettings proxySettings = const ProxySettings(),
    bool isRedeploy = false,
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

    final ioHttp = await ProxyService.createHttpClient(proxySettings);
    final client = IOClient(ioHttp);

    try {
      log(isRedeploy
          ? '1/5 Loading latest bundled Worker (v${BbblVersion.version}) for redeploy...'
          : '1/5 Preparing relay files...');
      final workerSource = await rootBundle.loadString('assets/relay/worker.js');
      final roomDoSource = await rootBundle.loadString('assets/relay/room_do.js');

      log('2/5 Detecting Cloudflare Account ID...');
      final accRes = await client
          .get(Uri.parse('$_apiBase/accounts?per_page=10'), headers: headers)
          .timeout(const Duration(seconds: 20));
      final accJson = _safeJson(accRes.body);
      if (accRes.statusCode != 200 || accJson['success'] != true) {
        return CloudflareDeployResult(
          success: false,
          message: _extractCfError(
            accJson,
            'Invalid API Token or missing Account Read permission.',
          ),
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
      final subRes = await client
          .get(
            Uri.parse('$_apiBase/accounts/$accountId/workers/subdomain'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 15));
      final subJson = _safeJson(subRes.body);
      final subdomain = (subJson['result'] is Map<String, dynamic>)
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
      final existingRes = await client
          .get(
            Uri.parse('$_apiBase/accounts/$accountId/workers/scripts/$safeName'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 15));
      final workerExists = existingRes.statusCode == 200;

      log(workerExists
          ? '4/5 Updating relay (chat history preserved)...'
          : '4/5 Uploading relay...');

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
        final streamed = await client.send(req).timeout(const Duration(seconds: 30));
        return http.Response.fromStream(streamed);
      }

      var uploadRes = await uploadWorker(metadata);
      var uploadJson = _safeJson(uploadRes.body);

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

      log('5/5 Verifying public workers.dev route...');
      await client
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
      log(isRedeploy
          ? 'Redeployed successfully! Latest Worker live at $wssUrl'
          : 'Deployed successfully! Relay URL: $wssUrl');

      return CloudflareDeployResult(
        success: true,
        message: isRedeploy
            ? 'BBBL Worker redeployed & updated to v${BbblVersion.version}!'
            : 'Relay deployed and live!',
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
    } finally {
      client.close();
    }
  }

  /// Tests an existing Relay URL through the active [ProxySettings]:
  /// 1) HTTP GET /health
  /// 2) HTTP GET /stats?room=CODE (SQLite DB telemetry)
  /// 3) Live WebSocket handshake + heartbeat RTT in milliseconds.
  Future<RelayConnectionTestResult> testConnection({
    required String relayUrl,
    required String roomCode,
    ProxySettings proxySettings = const ProxySettings(),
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
    String routeLabel = ProxyService.describeRoute(proxySettings);
    StorageStats? stats;

    try {
      final healthRes = await ProxyService.httpGet(
        healthUri,
        proxySettings,
        timeout: const Duration(seconds: 12),
      );
      routeLabel = healthRes.routeLabel;
      final healthJson = _safeJson(healthRes.body);
      httpOk = healthRes.statusCode == 200 && healthJson['ok'] == true;
      if (!httpOk) {
        return RelayConnectionTestResult(
          success: false,
          summary:
              'Health check failed (HTTP ${healthRes.statusCode}) via $routeLabel.',
          httpOk: false,
        );
      }

      final statsRes = await ProxyService.httpGet(
        statsUri,
        proxySettings,
        timeout: const Duration(seconds: 12),
      );
      final statsJson = _safeJson(statsRes.body);
      if (statsRes.statusCode == 200 &&
          statsJson['storage_stats'] is Map<String, dynamic>) {
        stats = StorageStats.fromJson(
          statsJson['storage_stats'] as Map<String, dynamic>,
        );
      }
    } catch (e) {
      return RelayConnectionTestResult(
        success: false,
        summary: 'HTTP health check unreachable ($routeLabel): $e',
      );
    }

    // Live WebSocket handshake + heartbeat RTT via ProxyService
    final sw = Stopwatch()..start();
    WebSocket? ws;
    StreamSubscription<dynamic>? sub;
    try {
      ws = await ProxyService.connectWebSocket(wsUri, proxySettings);

      final ackCompleter = Completer<int>();
      sub = ws.listen(
        (raw) {
          if (raw is String &&
              raw.contains('heartbeat_ack') &&
              !ackCompleter.isCompleted) {
            ackCompleter.complete(sw.elapsedMilliseconds);
          }
        },
        onError: (Object err) {
          if (!ackCompleter.isCompleted) ackCompleter.completeError(err);
        },
        onDone: () {
          if (!ackCompleter.isCompleted) {
            ackCompleter.completeError(
              const SocketException('WebSocket closed before heartbeat_ack'),
            );
          }
        },
      );

      ws.add(jsonEncode({'type': 'heartbeat'}));
      final rtt = await ackCompleter.future.timeout(const Duration(seconds: 8));
      await sub.cancel();
      await ws.close();

      return RelayConnectionTestResult(
        success: true,
        summary: 'Connected ($routeLabel) • HTTP OK • WebSocket RTT ${rtt}ms',
        httpOk: true,
        wsOk: true,
        rttMs: rtt,
        storageStats: stats,
      );
    } catch (e) {
      try {
        await sub?.cancel();
      } catch (_) {}
      try {
        await ws?.close();
      } catch (_) {}
      return RelayConnectionTestResult(
        success: false,
        summary: 'HTTP OK ($routeLabel), but WebSocket handshake failed: $e',
        httpOk: httpOk,
        wsOk: false,
        storageStats: stats,
      );
    }
  }

  /// Lists all Workers deployed on the user's Cloudflare account so they can inspect
  /// which Worker / SQLite Database is currently active in BBBL.
  Future<CloudflareAccountWorkersResult> listAccountWorkers({
    required String apiToken,
    String currentRelayUrl = '',
    ProxySettings proxySettings = const ProxySettings(),
  }) async {
    final token = apiToken.trim();
    if (token.isEmpty) {
      return const CloudflareAccountWorkersResult(
        success: false,
        message: 'Paste your Cloudflare API Token in the Cloudflare Relay tab first.',
      );
    }

    final headers = <String, String>{'Authorization': 'Bearer $token'};
    final ioHttp = await ProxyService.createHttpClient(proxySettings);
    final client = IOClient(ioHttp);
    try {
      final accRes = await client
          .get(Uri.parse('$_apiBase/accounts?per_page=10'), headers: headers)
          .timeout(const Duration(seconds: 15));
      final accJson = _safeJson(accRes.body);
      if (accRes.statusCode != 200 || accJson['success'] != true) {
        return CloudflareAccountWorkersResult(
          success: false,
          message: _extractCfError(accJson, 'Invalid API Token or missing Account Read permission.'),
        );
      }
      final accounts = (accJson['result'] as List<dynamic>?) ?? const [];
      if (accounts.isEmpty) {
        return const CloudflareAccountWorkersResult(
          success: false,
          message: 'No Cloudflare accounts found for this token.',
        );
      }
      final firstAcc = accounts.first as Map<String, dynamic>;
      final accountId = (firstAcc['id'] ?? '').toString();
      final accountName = (firstAcc['name'] ?? '').toString();

      String subdomain = '';
      try {
        final subRes = await client
            .get(Uri.parse('$_apiBase/accounts/$accountId/workers/subdomain'), headers: headers)
            .timeout(const Duration(seconds: 12));
        final subJson = _safeJson(subRes.body);
        if (subJson['result'] is Map<String, dynamic>) {
          subdomain = (subJson['result']['subdomain'] ?? '').toString();
        }
      } catch (_) {}

      final scriptsRes = await client
          .get(Uri.parse('$_apiBase/accounts/$accountId/workers/scripts'), headers: headers)
          .timeout(const Duration(seconds: 15));
      final scriptsJson = _safeJson(scriptsRes.body);
      if (scriptsRes.statusCode != 200 || scriptsJson['success'] != true) {
        return CloudflareAccountWorkersResult(
          success: false,
          message: _extractCfError(scriptsJson, 'Could not read Workers scripts list.'),
          accountName: accountName,
          subdomain: subdomain,
        );
      }

      final activeHost = (Uri.tryParse(currentRelayUrl.trim())?.host ?? '').toLowerCase();
      final rawList = (scriptsJson['result'] as List<dynamic>?) ?? const [];
      final workers = <CloudflareWorkerInfo>[];
      for (final item in rawList) {
        if (item is! Map<String, dynamic>) continue;
        final id = (item['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        final wss = subdomain.isNotEmpty ? 'wss://$id.$subdomain.workers.dev/ws' : '';
        final host = subdomain.isNotEmpty ? '$id.$subdomain.workers.dev'.toLowerCase() : '';
        final isActive = activeHost.isNotEmpty &&
            (activeHost == host || activeHost.startsWith('${id.toLowerCase()}.'));
        workers.add(
          CloudflareWorkerInfo(
            name: id,
            wssUrl: wss,
            modifiedOn: DateTime.tryParse((item['modified_on'] ?? '').toString()),
            isActiveRelay: isActive,
          ),
        );
      }
      workers.sort((a, b) {
        if (a.isActiveRelay != b.isActiveRelay) return a.isActiveRelay ? -1 : 1;
        final ta = a.modifiedOn?.millisecondsSinceEpoch ?? 0;
        final tb = b.modifiedOn?.millisecondsSinceEpoch ?? 0;
        return tb.compareTo(ta);
      });

      return CloudflareAccountWorkersResult(
        success: true,
        message: 'Found ${workers.length} Worker${workers.length == 1 ? '' : 's'} on account.',
        accountName: accountName,
        subdomain: subdomain,
        workers: workers,
      );
    } catch (e) {
      return CloudflareAccountWorkersResult(
        success: false,
        message: 'Failed to inspect Cloudflare Workers: $e',
      );
    } finally {
      client.close();
    }
  }

  /// Fetches live SQLite storage telemetry via HTTP GET /stats?room=CODE.
  Future<StorageStats?> fetchRoomStats({
    required String relayUrl,
    required String roomCode,
    ProxySettings proxySettings = const ProxySettings(),
  }) async {
    final wsUri = WsService.buildWebSocketUri(relayUrl, roomCode);
    if (wsUri == null) return null;
    final statsUri = wsUri.replace(
      scheme: wsUri.scheme == 'wss' ? 'https' : 'http',
      path: '/stats',
      queryParameters: {'room': roomCode.trim().toUpperCase()},
    );
    try {
      final res = await ProxyService.httpGet(
        statsUri,
        proxySettings,
        timeout: const Duration(seconds: 10),
      );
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
