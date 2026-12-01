import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:pulse_metrics/pulse_metrics.dart';

import '../net/read_only_client.dart';

sealed class AgentResult {
  const AgentResult();
}

class AgentOk extends AgentResult {
  const AgentOk(this.snapshot);
  final HostSnapshot snapshot;
}

enum AgentErrorKind {
  unreachable('Unreachable'),
  unauthorized('Token rejected'),
  notReady('Agent starting'),
  badResponse('Unexpected response'),
  tooNew('Update the app'),
  notInProfile('Not used in this profile'),
  identityMismatch('Different host');

  const AgentErrorKind(this.label);
  final String label;
}

class AgentError extends AgentResult implements Exception {
  const AgentError(this.kind, this.message);
  final AgentErrorKind kind;
  final String message;

  @override
  String toString() => message;
}

/// Fetches a snapshot from a monitoring agent. Never throws.
///
/// Redirects are not followed, so the token is only ever sent to the exact
/// address the user configured.
Future<AgentResult> fetchSnapshot(
  http.Client client,
  Uri base,
  String token, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final body = await _agentGet(client, base, '/v1/snapshot', token, timeout);
  if (body case final AgentError error) return error;
  try {
    return AgentOk(HostSnapshot.fromJson(jsonDecode(body as String)));
  } on UnsupportedSnapshotVersion catch (e) {
    return AgentError(AgentErrorKind.tooNew, e.toString());
  } on FormatException {
    return const AgentError(
      AgentErrorKind.badResponse,
      'The address answered, but not with a Nexus Pulse agent snapshot',
    );
  }
}

/// History for [window] (`1h`, `6h` or `24h`), or an [AgentError]. Agents
/// older than 0.3.0 answer 404, reported as [AgentErrorKind.badResponse].
/// Never throws.
Future<Object> fetchHistory(
  http.Client client,
  Uri base,
  String token,
  String window, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final body = await _agentGet(
    client,
    base,
    '/v1/history',
    token,
    timeout,
    query: {'window': window},
  );
  if (body case final AgentError error) {
    return error.message == 'HTTP 404 from the agent address'
        ? const AgentError(
            AgentErrorKind.badResponse,
            'This agent keeps no history. Update it to 0.3.0 or newer.',
          )
        : error;
  }
  try {
    return HostHistory.fromJson(jsonDecode(body as String)) ??
        const AgentError(AgentErrorKind.badResponse, 'Unreadable history');
  } on FormatException {
    return const AgentError(AgentErrorKind.badResponse, 'Unreadable history');
  }
}

/// GETs [path] from the agent with the bearer token, without following
/// redirects. Returns the body, or an [AgentError].
Future<Object> _agentGet(
  http.Client client,
  Uri base,
  String path,
  String token,
  Duration timeout, {
  Map<String, String>? query,
}) async {
  final readOnly = client is ReadOnlyClient ? client : ReadOnlyClient(client);
  final url = base.replace(
    path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}$path',
    queryParameters: query,
  );
  try {
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
    final response = await http.Response.fromStream(
      await readOnly.send(request).timeout(timeout),
    ).timeout(timeout);
    return switch (response.statusCode) {
      200 => response.body,
      401 || 403 => const AgentError(
        AgentErrorKind.unauthorized,
        'The agent rejected the token',
      ),
      429 => const AgentError(
        AgentErrorKind.unauthorized,
        'Too many failed attempts; the agent is refusing for a minute',
      ),
      503 => const AgentError(
        AgentErrorKind.notReady,
        'The agent has not collected its first sample yet',
      ),
      >= 300 && < 400 => const AgentError(
        AgentErrorKind.badResponse,
        'The agent address redirected; the token was not sent onward',
      ),
      final code => AgentError(
        AgentErrorKind.badResponse,
        'HTTP $code from the agent address',
      ),
    };
  } on TimeoutException {
    return const AgentError(AgentErrorKind.unreachable, 'Timed out');
  } on HandshakeException {
    return const AgentError(AgentErrorKind.unreachable, 'TLS handshake failed');
  } on SocketException catch (e) {
    return AgentError(
      AgentErrorKind.unreachable,
      'Cannot connect: ${e.osError?.message ?? e.message}',
    );
  } on http.ClientException catch (e) {
    return AgentError(
      AgentErrorKind.unreachable,
      'Network error: ${e.message}',
    );
  } on ReadOnlyViolation catch (e) {
    return AgentError(AgentErrorKind.badResponse, e.toString());
  }
}
