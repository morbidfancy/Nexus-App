import 'dart:convert';

import 'package:pulse_metrics/pulse_metrics.dart';

import 'devices.dart';
import 'version.dart';

/// A response independent of dart:io, so routing and auth are unit-tested.
class AgentResponse {
  const AgentResponse(this.status, this.body, {this.headers = const {}});
  final int status;
  final Map<String, Object?>? body;
  final Map<String, String> headers;
}

/// Compares two strings in time independent of where they differ.
bool constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length; i++) {
    diff |= x[i] ^ (i < y.length ? y[i] : 0);
  }
  return diff == 0;
}

/// Who a request is from.
sealed class Caller {
  const Caller();
  Set<Scope> get scopes;
}

/// The operator's static token: all scopes.
class StaticCaller extends Caller {
  const StaticCaller();
  @override
  Set<Scope> get scopes => Scope.values.toSet();
}

class DeviceCaller extends Caller {
  const DeviceCaller(this.device);
  final Device device;
  @override
  Set<Scope> get scopes => device.scopes;
}

/// Routes requests.
///
/// - `GET /v1/health`: liveness and host identity, no auth, no host data.
/// - `GET /v1/snapshot`: latest snapshot; needs a token with the `metrics`
///   scope. Containers are removed unless the caller has `containers`.
/// - `POST /v1/pair`: exchanges a single-use enrollment code for a device
///   token. Only changes the agent's own device list.
/// - `POST /v1/devices/self/revoke`: a device revokes its own token.
///
/// Every other method or path is refused. Nothing here changes the host.
class AgentHandler {
  AgentHandler({
    required this.latest,
    this.history,
    this.token,
    this.devices,
    DateTime Function()? clock,
    this.maxFailures = 10,
    this.lockout = const Duration(minutes: 1),
  }) : _clock = clock ?? DateTime.now;

  /// Static operator token; null when only paired devices are used.
  final String? token;

  /// Paired devices; null when pairing is disabled (no state directory).
  final DeviceRegistry? devices;

  /// Latest collected snapshot, or null before the first collection.
  final HostSnapshot? Function() latest;

  /// Recent history for a window; null when history is not kept.
  final HostHistory Function(Duration window)? history;

  /// Windows `GET /v1/history?window=` accepts.
  static const historyWindows = {
    '1h': Duration(hours: 1),
    '6h': Duration(hours: 6),
    '24h': Duration(hours: 24),
  };
  final DateTime Function() _clock;
  final int maxFailures;
  final Duration lockout;
  final _failures = <String, List<DateTime>>{};

  static const _jsonHeaders = {
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
  };

  static const _postPaths = {'/v1/pair', '/v1/devices/self/revoke'};

  Future<AgentResponse> handle({
    required String method,
    required String path,
    required String? authorization,
    required String clientAddress,
    Map<String, String> query = const {},
    String? body,
  }) async {
    final m = method.toUpperCase();
    final isRead = m == 'GET' || m == 'HEAD';
    final isAllowedPost = m == 'POST' && _postPaths.contains(path);
    if (!isRead && !isAllowedPost) {
      return const AgentResponse(
        405,
        {'error': 'Only GET and HEAD, plus pairing, are allowed'},
        headers: {..._jsonHeaders, 'allow': 'GET, HEAD'},
      );
    }
    switch ((m == 'POST', path)) {
      case (false, '/v1/health'):
        return AgentResponse(200, {
          'status': 'ok',
          'agentVersion': agentVersion,
          'schema': snapshotSchemaVersion,
          if (devices != null) 'hostId': devices!.hostId,
          'pairing': devices != null,
        }, headers: _jsonHeaders);
      case (false, '/v1/snapshot'):
        return _snapshot(authorization, clientAddress);
      case (false, '/v1/history'):
        return _history(authorization, clientAddress, query['window']);
      case (true, '/v1/pair'):
        return _pair(body, clientAddress);
      case (true, '/v1/devices/self/revoke'):
        return _revokeSelf(authorization, clientAddress);
      default:
        return const AgentResponse(404, {
          'error': 'Not found',
        }, headers: _jsonHeaders);
    }
  }

  Future<AgentResponse> _snapshot(String? auth, String client) async {
    if (_lockedOut(client)) return _tooMany;
    final caller = await _authenticate(auth);
    if (caller == null) {
      _recordFailure(client);
      return _unauthorized;
    }
    _failures.remove(client);
    if (!caller.scopes.contains(Scope.metrics)) {
      return const AgentResponse(403, {
        'error': 'This device may not read host metrics',
      }, headers: _jsonHeaders);
    }
    final snapshot = latest();
    if (snapshot == null) {
      return const AgentResponse(
        503,
        {'error': 'First sample not collected yet'},
        headers: {..._jsonHeaders, 'retry-after': '5'},
      );
    }
    final json = snapshot.toJson();
    if (devices != null) json['hostId'] = devices!.hostId;
    if (!caller.scopes.contains(Scope.containers)) {
      json['containers'] = const Unsupported<Object?>(
        'This device is not permitted to read containers',
      ).toJson((v) => v);
    }
    return AgentResponse(200, json, headers: _jsonHeaders);
  }

  Future<AgentResponse> _history(
    String? auth,
    String client,
    String? window,
  ) async {
    if (_lockedOut(client)) return _tooMany;
    final caller = await _authenticate(auth);
    if (caller == null) {
      _recordFailure(client);
      return _unauthorized;
    }
    _failures.remove(client);
    if (!caller.scopes.contains(Scope.metrics)) {
      return const AgentResponse(403, {
        'error': 'This device may not read host metrics',
      }, headers: _jsonHeaders);
    }
    final source = history;
    if (source == null) {
      return const AgentResponse(404, {
        'error': 'History is not kept by this agent',
      }, headers: _jsonHeaders);
    }
    final duration = historyWindows[window ?? '1h'];
    if (duration == null) {
      return const AgentResponse(400, {
        'error': 'window must be 1h, 6h or 24h',
      }, headers: _jsonHeaders);
    }
    return AgentResponse(200, source(duration).toJson(), headers: _jsonHeaders);
  }

  Future<AgentResponse> _pair(String? body, String client) async {
    final registry = devices;
    if (registry == null) {
      return const AgentResponse(404, {
        'error': 'Pairing is not enabled on this agent',
      }, headers: _jsonHeaders);
    }
    if (_lockedOut(client)) return _tooMany;
    String? code;
    try {
      final json = jsonDecode(body ?? '');
      if (json is Map && json['code'] is String) code = json['code'] as String;
    } on FormatException {
      code = null;
    }
    if (code == null) {
      _recordFailure(client);
      return const AgentResponse(400, {
        'error': 'Send {"code": "..."}',
      }, headers: _jsonHeaders);
    }
    await registry.refresh();
    final result = await registry.redeem(code, now: _clock());
    if (result == null) {
      _recordFailure(client);
      return const AgentResponse(403, {
        'error': 'The pairing code is invalid, used or expired',
      }, headers: _jsonHeaders);
    }
    _failures.remove(client);
    return AgentResponse(200, result.toJson(), headers: _jsonHeaders);
  }

  Future<AgentResponse> _revokeSelf(String? auth, String client) async {
    if (_lockedOut(client)) return _tooMany;
    final caller = await _authenticate(auth);
    if (caller is! DeviceCaller) {
      _recordFailure(client);
      return _unauthorized;
    }
    await devices!.revoke(caller.device.id);
    return const AgentResponse(204, null, headers: _jsonHeaders);
  }

  Future<Caller?> _authenticate(String? header) async {
    if (header == null) return null;
    final match = RegExp(r'^Bearer\s+(.+)$').firstMatch(header.trim());
    if (match == null) return null;
    final presented = match.group(1)!;
    final staticToken = token;
    if (staticToken != null && constantTimeEquals(presented, staticToken)) {
      return const StaticCaller();
    }
    final registry = devices;
    if (registry == null) return null;
    await registry.refresh();
    final device = registry.authenticate(presented);
    return device == null ? null : DeviceCaller(device);
  }

  static const _unauthorized = AgentResponse(
    401,
    {'error': 'Missing, invalid or revoked token'},
    headers: {..._jsonHeaders, 'www-authenticate': 'Bearer'},
  );

  static const _tooMany = AgentResponse(
    429,
    {'error': 'Too many failed attempts; try again later'},
    headers: {..._jsonHeaders, 'retry-after': '60'},
  );

  void _recordFailure(String client) =>
      (_failures[client] ??= []).add(_clock());

  bool _lockedOut(String client) {
    final now = _clock();
    final recent = (_failures[client] ?? const [])
        .where((t) => now.difference(t) < lockout)
        .toList();
    if (recent.isEmpty) {
      _failures.remove(client);
    } else {
      _failures[client] = recent;
    }
    return recent.length >= maxFailures;
  }
}
