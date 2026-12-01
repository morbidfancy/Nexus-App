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

class AgentError extends AgentResult {
  const AgentError(this.kind, this.message);
  final AgentErrorKind kind;
  final String message;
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
  final readOnly = client is ReadOnlyClient ? client : ReadOnlyClient(client);
  final url = base.replace(
    path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/v1/snapshot',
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
    switch (response.statusCode) {
      case 200:
        break;
      case 401 || 403:
        return const AgentError(
          AgentErrorKind.unauthorized,
          'The agent rejected the token',
        );
      case 429:
        return const AgentError(
          AgentErrorKind.unauthorized,
          'Too many failed attempts; the agent is refusing for a minute',
        );
      case 503:
        return const AgentError(
          AgentErrorKind.notReady,
          'The agent has not collected its first sample yet',
        );
      case >= 300 && < 400:
        return const AgentError(
          AgentErrorKind.badResponse,
          'The agent address redirected; the token was not sent onward',
        );
      default:
        return AgentError(
          AgentErrorKind.badResponse,
          'HTTP ${response.statusCode} from the agent address',
        );
    }
    try {
      return AgentOk(HostSnapshot.fromJson(jsonDecode(response.body)));
    } on UnsupportedSnapshotVersion catch (e) {
      return AgentError(AgentErrorKind.tooNew, e.toString());
    } on FormatException {
      return const AgentError(
        AgentErrorKind.badResponse,
        'The address answered, but not with a Nexus Pulse agent snapshot',
      );
    }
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
