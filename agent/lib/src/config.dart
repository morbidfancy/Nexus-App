import 'collector.dart';

class ConfigError implements Exception {
  ConfigError(this.message);
  final String message;
  @override
  String toString() => 'Configuration error: $message';
}

/// Agent settings from environment variables. The token itself is never
/// included in [toString] or logs.
class AgentConfig {
  const AgentConfig({
    required this.bindAddress,
    required this.port,
    required this.token,
    required this.interval,
    this.stateDir,
    this.pairUrl,
    required this.paths,
    required this.includeMounts,
    required this.excludeInterfaces,
    this.dockerApi,
    this.containerInterval = const Duration(seconds: 30),
    this.ntfyUrl,
    this.ntfyToken,
  });

  final String bindAddress;
  final int port;

  /// Static operator token; null when only paired devices are used.
  final String? token;
  final Duration interval;

  /// Directory for host identity and paired devices. Null disables pairing.
  final String? stateDir;

  /// Address phones should use, written into pairing QR codes.
  final Uri? pairUrl;
  final CollectorPaths paths;
  final Set<String> includeMounts;
  final RegExp? excludeInterfaces;

  /// HTTP endpoint of a restricted Docker API proxy. Null disables container
  /// monitoring. A Unix socket is never accepted.
  final Uri? dockerApi;
  final Duration containerInterval;

  /// ntfy topic URL alerts are posted to; null turns notifications off.
  /// Not logged: on a public ntfy server the topic name is the secret.
  final Uri? ntfyUrl;

  /// Access token for a protected ntfy topic. Never logged.
  final String? ntfyToken;

  static const minTokenLength = 32;

  /// Reads `NEXUS_AGENT_*` variables. [readFile] loads the token file
  /// (for Docker or Infisical-injected secrets).
  static Future<AgentConfig> fromEnvironment(
    Map<String, String> env, {
    required Future<String?> Function(String path) readFile,
  }) async {
    String? get(String name) {
      final v = env['NEXUS_AGENT_$name']?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    var token = get('TOKEN');
    final tokenFile = get('TOKEN_FILE');
    if (token == null && tokenFile != null) {
      token = (await readFile(tokenFile))?.trim();
      if (token == null) {
        throw ConfigError('Cannot read NEXUS_AGENT_TOKEN_FILE');
      }
    }
    final stateDir = get('STATE_DIR');
    if (token == null && stateDir == null) {
      throw ConfigError(
        'Set NEXUS_AGENT_TOKEN, NEXUS_AGENT_TOKEN_FILE or NEXUS_AGENT_STATE_DIR '
        '(for paired devices)',
      );
    }
    if (token != null && token.length < minTokenLength) {
      throw ConfigError(
        'The token must be at least $minTokenLength characters',
      );
    }

    final bind = get('BIND') ?? '127.0.0.1';
    final wildcard = bind == '0.0.0.0' || bind == '::';
    if (wildcard && get('ALLOW_ALL_INTERFACES') != 'true') {
      throw ConfigError(
        'Refusing to listen on all interfaces. Bind to a private address '
        '(for example the Tailscale IP), or set '
        'NEXUS_AGENT_ALLOW_ALL_INTERFACES=true deliberately.',
      );
    }

    final port = int.tryParse(get('PORT') ?? '9465');
    if (port == null || port < 1 || port > 65535) {
      throw ConfigError('NEXUS_AGENT_PORT must be 1-65535');
    }
    final seconds = int.tryParse(get('INTERVAL_SECONDS') ?? '10');
    if (seconds == null || seconds < 2 || seconds > 300) {
      throw ConfigError('NEXUS_AGENT_INTERVAL_SECONDS must be 2-300');
    }
    final exclude = get('EXCLUDE_INTERFACES');
    final dockerRaw = get('DOCKER_API');
    Uri? dockerApi;
    if (dockerRaw != null) {
      dockerApi = Uri.tryParse(dockerRaw);
      if (dockerApi == null ||
          (dockerApi.scheme != 'http' && dockerApi.scheme != 'https') ||
          dockerApi.host.isEmpty) {
        throw ConfigError(
          'NEXUS_AGENT_DOCKER_API must be an http(s) URL of a restricted '
          'Docker API proxy. Unix sockets are not accepted.',
        );
      }
    }
    final containerSeconds = int.tryParse(
      get('CONTAINER_INTERVAL_SECONDS') ?? '30',
    );
    if (containerSeconds == null ||
        containerSeconds < 10 ||
        containerSeconds > 600) {
      throw ConfigError(
        'NEXUS_AGENT_CONTAINER_INTERVAL_SECONDS must be 10-600',
      );
    }
    final pairRaw = get('PAIR_URL');
    final pairUrl = pairRaw == null
        ? Uri(scheme: 'http', host: bind, port: port)
        : Uri.tryParse(pairRaw);
    if (pairUrl == null ||
        (pairUrl.scheme != 'http' && pairUrl.scheme != 'https') ||
        pairUrl.host.isEmpty) {
      throw ConfigError('NEXUS_AGENT_PAIR_URL must be an http(s) URL');
    }
    final ntfyRaw = get('NTFY_URL');
    Uri? ntfyUrl;
    if (ntfyRaw != null) {
      ntfyUrl = Uri.tryParse(ntfyRaw);
      if (ntfyUrl == null ||
          (ntfyUrl.scheme != 'http' && ntfyUrl.scheme != 'https') ||
          ntfyUrl.host.isEmpty ||
          ntfyUrl.pathSegments.where((p) => p.isNotEmpty).isEmpty) {
        throw ConfigError(
          'NEXUS_AGENT_NTFY_URL must be the http(s) URL of an ntfy topic, '
          'for example https://ntfy.example.com/nexus-alerts',
        );
      }
    }
    var ntfyToken = get('NTFY_TOKEN');
    final ntfyTokenFile = get('NTFY_TOKEN_FILE');
    if (ntfyToken == null && ntfyTokenFile != null) {
      ntfyToken = (await readFile(ntfyTokenFile))?.trim();
      if (ntfyToken == null || ntfyToken.isEmpty) {
        throw ConfigError('Cannot read NEXUS_AGENT_NTFY_TOKEN_FILE');
      }
    }
    return AgentConfig(
      bindAddress: bind,
      port: port,
      token: token,
      stateDir: stateDir,
      pairUrl: pairUrl,
      interval: Duration(seconds: seconds),
      paths: CollectorPaths(
        procRoot: get('PROC_ROOT') ?? '/proc',
        sysRoot: get('SYS_ROOT') ?? '/sys',
        hostRoot: get('HOST_ROOT') ?? '/',
      ),
      includeMounts: {
        for (final m in (get('MOUNTS') ?? '').split(','))
          if (m.trim().isNotEmpty) m.trim(),
      },
      excludeInterfaces: exclude == null ? null : RegExp(exclude),
      dockerApi: dockerApi,
      containerInterval: Duration(seconds: containerSeconds),
      ntfyUrl: ntfyUrl,
      ntfyToken: ntfyToken,
    );
  }

  @override
  String toString() =>
      'AgentConfig(bind: $bindAddress:$port, interval: ${interval.inSeconds}s, '
      'proc: ${paths.procRoot}, sys: ${paths.sysRoot}, host: ${paths.hostRoot}, '
      'mounts: ${includeMounts.isEmpty ? 'auto' : includeMounts.join(',')}, '
      'containers: ${dockerApi == null ? 'off' : 'every ${containerInterval.inSeconds}s'}, '
      'pairing: ${stateDir == null ? 'off' : 'on'}, '
      'alerts to ntfy: ${ntfyUrl == null ? 'off' : 'on'}, '
      'static token: ${token == null ? 'none' : '<redacted>'})';
}
