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
    required this.paths,
    required this.includeMounts,
    required this.excludeInterfaces,
  });

  final String bindAddress;
  final int port;
  final String token;
  final Duration interval;
  final CollectorPaths paths;
  final Set<String> includeMounts;
  final RegExp? excludeInterfaces;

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
    if (token == null) {
      throw ConfigError('Set NEXUS_AGENT_TOKEN or NEXUS_AGENT_TOKEN_FILE');
    }
    if (token.length < minTokenLength) {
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
    return AgentConfig(
      bindAddress: bind,
      port: port,
      token: token,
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
    );
  }

  @override
  String toString() =>
      'AgentConfig(bind: $bindAddress:$port, interval: ${interval.inSeconds}s, '
      'proc: ${paths.procRoot}, sys: ${paths.sysRoot}, host: ${paths.hostRoot}, '
      'mounts: ${includeMounts.isEmpty ? 'auto' : includeMounts.join(',')}, '
      'token: <redacted>)';
}
