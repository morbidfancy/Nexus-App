import 'dart:convert';

import 'package:pulse_metrics/pulse_metrics.dart';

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

/// Routes requests. Read-only: GET and HEAD only, two endpoints.
///
/// - `GET /v1/health`: liveness, no auth, reveals no host data.
/// - `GET /v1/snapshot`: latest snapshot, requires `Authorization: Bearer`.
class AgentHandler {
  AgentHandler({
    required this.token,
    required this.latest,
    DateTime Function()? clock,
    this.maxFailures = 10,
    this.lockout = const Duration(minutes: 1),
  }) : _clock = clock ?? DateTime.now;

  final String token;

  /// Latest collected snapshot, or null before the first collection.
  final HostSnapshot? Function() latest;
  final DateTime Function() _clock;
  final int maxFailures;
  final Duration lockout;
  final _failures = <String, List<DateTime>>{};

  static const _jsonHeaders = {
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
  };

  AgentResponse handle({
    required String method,
    required String path,
    required String? authorization,
    required String clientAddress,
  }) {
    final m = method.toUpperCase();
    if (m != 'GET' && m != 'HEAD') {
      return const AgentResponse(
        405,
        {'error': 'Read-only agent: only GET and HEAD are allowed'},
        headers: {..._jsonHeaders, 'allow': 'GET, HEAD'},
      );
    }
    switch (path) {
      case '/v1/health':
        return const AgentResponse(200, {
          'status': 'ok',
          'agentVersion': agentVersion,
          'schema': snapshotSchemaVersion,
        }, headers: _jsonHeaders);
      case '/v1/snapshot':
        if (_lockedOut(clientAddress)) {
          return const AgentResponse(
            429,
            {'error': 'Too many failed attempts; try again later'},
            headers: {..._jsonHeaders, 'retry-after': '60'},
          );
        }
        if (!_authorized(authorization)) {
          _recordFailure(clientAddress);
          return const AgentResponse(
            401,
            {'error': 'Missing or invalid token'},
            headers: {..._jsonHeaders, 'www-authenticate': 'Bearer'},
          );
        }
        _failures.remove(clientAddress);
        final snapshot = latest();
        if (snapshot == null) {
          return const AgentResponse(
            503,
            {'error': 'First sample not collected yet'},
            headers: {..._jsonHeaders, 'retry-after': '5'},
          );
        }
        return AgentResponse(200, snapshot.toJson(), headers: _jsonHeaders);
      default:
        return const AgentResponse(404, {
          'error': 'Not found',
        }, headers: _jsonHeaders);
    }
  }

  bool _authorized(String? header) {
    if (header == null) return false;
    final match = RegExp(r'^Bearer\s+(.+)$').firstMatch(header.trim());
    return match != null && constantTimeEquals(match.group(1)!, token);
  }

  void _recordFailure(String client) {
    final now = _clock();
    (_failures[client] ??= []).add(now);
  }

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
