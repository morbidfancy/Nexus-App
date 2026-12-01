/// Pairing between the app and a monitoring agent.
///
/// Flow: the operator runs `nexus-pulse-agent pair` on the host (the explicit
/// host-side approval). It prints a [PairingLink] as a QR code. The phone
/// scans it, the user confirms, and the app redeems the single-use code for a
/// per-device token with the scopes the operator chose.
library;

/// What a paired device may read.
enum Scope {
  /// Host metrics: CPU, memory, storage, network, uptime, OS.
  metrics,

  /// Container list and container resource usage.
  containers,

  /// Change the agent's alert rules and send a test notification. Reading
  /// alerts only needs [metrics].
  alerts;

  static Scope? fromName(Object? name) =>
      values.where((s) => s.name == name).firstOrNull;

  static Set<Scope> parseList(Object? raw) => {
    if (raw is List)
      for (final r in raw) ?fromName(r),
    if (raw is String)
      for (final r in raw.split(',')) ?fromName(r.trim()),
  };
}

const pairingScheme = 'nexuspulse';

/// Contents of the pairing QR code.
class PairingLink {
  const PairingLink({
    required this.agentUrl,
    required this.code,
    required this.hostId,
    required this.hostName,
    required this.expiresAt,
  });

  /// Where the phone should reach the agent (normally its Tailscale address).
  final Uri agentUrl;

  /// Single-use enrollment code. Expires at [expiresAt].
  final String code;

  /// Identity of the host; the app pins it and checks it on every reading.
  final String hostId;
  final String hostName;
  final DateTime expiresAt;

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);

  @override
  String toString() => Uri(
    scheme: pairingScheme,
    host: 'pair',
    queryParameters: {
      'u': agentUrl.toString(),
      'c': code,
      'h': hostId,
      'n': hostName,
      'e': '${expiresAt.toUtc().millisecondsSinceEpoch ~/ 1000}',
    },
  ).toString();

  /// Parses a scanned or pasted link. Throws [FormatException] when anything
  /// is missing or malformed.
  static PairingLink parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != pairingScheme || uri.host != 'pair') {
      throw const FormatException('Not a Nexus Pulse pairing link');
    }
    final q = uri.queryParameters;
    final agent = Uri.tryParse(q['u'] ?? '');
    if (agent == null ||
        (agent.scheme != 'http' && agent.scheme != 'https') ||
        agent.host.isEmpty) {
      throw const FormatException(
        'The pairing link has no valid agent address',
      );
    }
    final code = q['c'] ?? '';
    if (!RegExp(r'^[A-Za-z0-9_-]{16,}$').hasMatch(code)) {
      throw const FormatException('The pairing link has no valid code');
    }
    final hostId = q['h'] ?? '';
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(hostId)) {
      throw const FormatException(
        'The pairing link has no valid host identity',
      );
    }
    final seconds = int.tryParse(q['e'] ?? '');
    if (seconds == null) {
      throw const FormatException('The pairing link has no expiry');
    }
    return PairingLink(
      agentUrl: agent,
      code: code,
      hostId: hostId,
      hostName: (q['n'] ?? '').trim().isEmpty ? 'Host' : q['n']!.trim(),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      ),
    );
  }
}

/// Short form of a host id for people to compare, e.g. `3f2a-91c0-77de`.
String shortFingerprint(String hostId) {
  final s = hostId.length >= 12 ? hostId.substring(0, 12) : hostId;
  return [
    for (var i = 0; i < s.length; i += 4)
      s.substring(i, i + 4 > s.length ? s.length : i + 4),
  ].join('-');
}

/// Response to `POST /v1/pair` with a valid code.
class PairingResult {
  const PairingResult({
    required this.deviceId,
    required this.token,
    required this.scopes,
    required this.hostId,
  });

  final String deviceId;
  final String token;
  final Set<Scope> scopes;
  final String hostId;

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'token': token,
    'scopes': [for (final s in scopes) s.name],
    'hostId': hostId,
  };

  static PairingResult fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Pairing response');
    final deviceId = json['deviceId'];
    final token = json['token'];
    final hostId = json['hostId'];
    if (deviceId is! String || token is! String || token.length < 32) {
      throw const FormatException('Pairing response is missing the token');
    }
    if (hostId is! String) throw const FormatException('Pairing response host');
    return PairingResult(
      deviceId: deviceId,
      token: token,
      scopes: Scope.parseList(json['scopes']),
      hostId: hostId,
    );
  }
}
