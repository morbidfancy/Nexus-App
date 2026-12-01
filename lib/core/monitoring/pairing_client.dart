import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:pulse_metrics/pulse_metrics.dart';

import '../net/read_only_client.dart';

sealed class PairingOutcome {
  const PairingOutcome();
}

class Paired extends PairingOutcome {
  const Paired(this.result);
  final PairingResult result;
}

class PairingFailed extends PairingOutcome {
  const PairingFailed(this.message);
  final String message;
}

final _pairWrite = AllowedWrite(
  'POST',
  RegExp(r'/v1/pair$'),
  'Redeems a single-use pairing code; changes only the agent device list',
);

final _revokeWrite = AllowedWrite(
  'POST',
  RegExp(r'/v1/devices/self/revoke$'),
  'Revokes this phone’s own token; changes only the agent device list',
);

Uri _at(Uri base, String path) =>
    base.replace(path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}$path');

/// Redeems [link] after confirming the agent's identity matches the QR code.
///
/// The code is only sent once `/v1/health` reports the same host identity as
/// the link, and the returned identity is checked again. Never throws.
Future<PairingOutcome> redeemPairing(
  http.Client raw,
  PairingLink link, {
  required DateTime now,
  Duration timeout = const Duration(seconds: 8),
}) async {
  if (link.isExpired(now)) {
    return const PairingFailed(
      'This pairing code has expired. Run the pair command on the host again.',
    );
  }
  final client = ReadOnlyClient(raw, allowedWrites: [_pairWrite]);
  try {
    final health = await client
        .get(_at(link.agentUrl, '/v1/health'))
        .timeout(timeout);
    final healthJson = jsonDecode(health.body);
    if (health.statusCode != 200 || healthJson is! Map) {
      return const PairingFailed(
        'The address did not answer as a Nexus Pulse agent',
      );
    }
    if (healthJson['hostId'] != link.hostId) {
      return const PairingFailed(
        'The agent at this address is a different host than the one in the '
        'QR code. The code was not sent.',
      );
    }
    final request = http.Request('POST', _at(link.agentUrl, '/v1/pair'))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({'code': link.code});
    final response = await http.Response.fromStream(
      await client.send(request).timeout(timeout),
    ).timeout(timeout);
    switch (response.statusCode) {
      case 200:
        break;
      case 403:
        return const PairingFailed(
          'The code was invalid, already used or expired',
        );
      case 429:
        return const PairingFailed('Too many attempts; wait a minute');
      default:
        return PairingFailed('Pairing failed (HTTP ${response.statusCode})');
    }
    final result = PairingResult.fromJson(jsonDecode(response.body));
    if (result.hostId != link.hostId) {
      return const PairingFailed(
        'The agent answered with a different host identity',
      );
    }
    return Paired(result);
  } on FormatException {
    return const PairingFailed('The agent sent an unexpected answer');
  } on TimeoutException {
    return const PairingFailed(
      'Timed out. Check that you are on the host’s network.',
    );
  } on SocketException catch (e) {
    return PairingFailed('Cannot connect: ${e.osError?.message ?? e.message}');
  } on http.ClientException catch (e) {
    return PairingFailed('Network error: ${e.message}');
  } on ReadOnlyViolation catch (e) {
    return PairingFailed(e.toString());
  }
}

/// Asks the agent to revoke this phone's token. Returns true when the agent
/// confirmed. Never throws.
Future<bool> revokeSelf(
  http.Client raw,
  Uri agent,
  String token, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final client = ReadOnlyClient(raw, allowedWrites: [_revokeWrite]);
  try {
    final request = http.Request('POST', _at(agent, '/v1/devices/self/revoke'))
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token';
    final response = await client.send(request).timeout(timeout);
    await response.stream.drain<void>();
    return response.statusCode == 204;
  } on Object {
    return false;
  }
}
