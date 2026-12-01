import 'slug.dart';

enum LaunchBehavior { externalBrowser }

/// Global URL defaults. Deployment-specific values (the base domain and any
/// per-service subdomains) come from the user or an imported profile; the app
/// ships with no real domain built in.
class UrlSettings {
  const UrlSettings({
    this.baseDomain,
    this.protocol = 'https',
    this.defaultPath = '/',
    this.subdomainOverrides = const {},
    this.launchBehavior = LaunchBehavior.externalBrowser,
    this.traefikAddresses = const {},
  });

  /// Base domain for generated Traefik subdomains. Null until configured.
  final String? baseDomain;

  /// `https` by default; Traefik terminates TLS where configured.
  final String protocol;

  final String defaultPath;

  /// Per-integration subdomain overrides from a profile, keyed by slug
  /// (for example `immich` → `photos`).
  final Map<String, String> subdomainOverrides;

  final LaunchBehavior launchBehavior;

  /// Traefik's address on private networks, keyed by network kind name (for
  /// example `tailscale` → `100.64.0.5`), as `host` or `host:port`.
  final Map<String, String> traefikAddresses;

  UrlSettings copyWith({
    String? baseDomain,
    bool clearBaseDomain = false,
    String? protocol,
    String? defaultPath,
    Map<String, String>? subdomainOverrides,
    Map<String, String>? traefikAddresses,
  }) {
    return UrlSettings(
      baseDomain: clearBaseDomain ? null : (baseDomain ?? this.baseDomain),
      protocol: protocol ?? this.protocol,
      defaultPath: defaultPath ?? this.defaultPath,
      subdomainOverrides: subdomainOverrides ?? this.subdomainOverrides,
      launchBehavior: launchBehavior,
      traefikAddresses: traefikAddresses ?? this.traefikAddresses,
    );
  }

  Map<String, Object?> toJson() => {
    if (baseDomain != null) 'baseDomain': baseDomain,
    'protocol': protocol,
    'defaultPath': defaultPath,
    'subdomainOverrides': subdomainOverrides,
    'launchBehavior': launchBehavior.name,
    if (traefikAddresses.isNotEmpty) 'traefikAddresses': traefikAddresses,
  };

  /// Parses untrusted JSON, keeping only valid values.
  static UrlSettings fromJson(Object? json) {
    if (json is! Map) return const UrlSettings();
    final base = json['baseDomain'];
    final protocol = json['protocol'];
    final path = json['defaultPath'];
    final overrides = json['subdomainOverrides'];
    return UrlSettings(
      baseDomain: base is String && isValidDomain(base) ? base : null,
      protocol: protocol == 'http' ? 'http' : 'https',
      defaultPath: path is String && path.startsWith('/') ? path : '/',
      subdomainOverrides: {
        if (overrides is Map)
          for (final e in overrides.entries)
            if (e.key is String &&
                e.value is String &&
                isValidSubdomain(e.value as String))
              e.key as String: e.value as String,
      },
      traefikAddresses: {
        if (json['traefikAddresses'] case final Map<Object?, Object?> raw)
          for (final e in raw.entries)
            if (e.key is String &&
                e.value is String &&
                isValidHostPort(e.value as String))
              e.key as String: (e.value as String).trim(),
      },
    );
  }
}

/// `host` or `host:port` without a scheme or path; host is an IP or DNS name.
bool isValidHostPort(String value) {
  final v = value.trim();
  if (v.isEmpty || v.contains('/') || v.contains('://')) return false;
  final uri = Uri.tryParse('http://$v');
  return uri != null && uri.host.isNotEmpty && uri.path.isEmpty;
}
