/// How a private endpoint is reached.
enum NetworkKind {
  lan('LAN'),
  tailscale('Tailscale'),
  wireguard('WireGuard'),
  pangolin('Pangolin'),
  twingate('Twingate'),
  customHttps('Custom HTTPS');

  const NetworkKind(this.label);
  final String label;

  static NetworkKind? fromName(Object? name) {
    for (final k in values) {
      if (k.name == name) return k;
    }
    return null;
  }
}

/// A private or custom endpoint for an instance.
class PrivateEndpoint {
  const PrivateEndpoint({
    required this.kind,
    required this.url,
    this.priority = 0,
  });

  final NetworkKind kind;
  final String url;

  /// Lower runs first among endpoints of the same kind.
  final int priority;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'url': url,
    'priority': priority,
  };

  static PrivateEndpoint? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = NetworkKind.fromName(json['kind']);
    final url = json['url'];
    if (kind == null || url is! String || url.trim().isEmpty) return null;
    final priority = json['priority'];
    return PrivateEndpoint(
      kind: kind,
      url: url,
      priority: priority is int ? priority : 0,
    );
  }
}

/// An explicitly selected direct IP (or hostname) and port.
class DirectAddress {
  const DirectAddress({
    required this.host,
    required this.port,
    this.scheme = 'http',
  });

  final String host;
  final int port;
  final String scheme;

  Map<String, Object?> toJson() => {
    'host': host,
    'port': port,
    'scheme': scheme,
  };

  static DirectAddress? fromJson(Object? json) {
    if (json is! Map) return null;
    final host = json['host'];
    final port = json['port'];
    final scheme = json['scheme'];
    if (host is! String || host.isEmpty || port is! int) return null;
    if (port < 1 || port > 65535) return null;
    return DirectAddress(
      host: host,
      port: port,
      scheme: scheme == 'https' ? 'https' : 'http',
    );
  }
}

const _unset = Object();

/// One configured service on one host. Several instances may share an
/// integration (for example two Radarr servers).
class ServiceInstance {
  const ServiceInstance({
    required this.id,
    required this.integrationSlug,
    required this.displayName,
    required this.slug,
    this.hostId = 'default',
    this.urlOverride,
    this.customDomain,
    this.subdomain,
    this.path,
    this.direct,
    this.privateEndpoints = const [],
    this.favorite = false,
    this.category,
    this.lastOpenedAt,
  });

  final String id;
  final String integrationSlug;
  final String displayName;

  /// Normalized slug; the default subdomain.
  final String slug;
  final String hostId;

  /// 1. Explicit full URL for the Traefik route. Wins over everything else.
  final String? urlOverride;

  /// 2. Custom domain, optionally combined with [subdomain].
  final String? customDomain;

  /// Subdomain used instead of the slug (with the base or custom domain).
  final String? subdomain;

  /// 4. Path appended to the resolved address.
  final String? path;

  /// 5. Explicit direct IP/host and port.
  final DirectAddress? direct;

  /// 6. Private-network endpoints.
  final List<PrivateEndpoint> privateEndpoints;

  final bool favorite;

  /// User-defined category name; overrides the integration's category.
  final String? category;

  /// When the service was last opened from Nexus Pulse (for "recent").
  final DateTime? lastOpenedAt;

  ServiceInstance copyWith({
    String? displayName,
    Object? urlOverride = _unset,
    Object? customDomain = _unset,
    Object? subdomain = _unset,
    Object? path = _unset,
    Object? direct = _unset,
    List<PrivateEndpoint>? privateEndpoints,
    bool? favorite,
    Object? category = _unset,
    DateTime? lastOpenedAt,
  }) {
    return ServiceInstance(
      id: id,
      integrationSlug: integrationSlug,
      displayName: displayName ?? this.displayName,
      slug: slug,
      hostId: hostId,
      urlOverride: identical(urlOverride, _unset)
          ? this.urlOverride
          : urlOverride as String?,
      customDomain: identical(customDomain, _unset)
          ? this.customDomain
          : customDomain as String?,
      subdomain: identical(subdomain, _unset)
          ? this.subdomain
          : subdomain as String?,
      path: identical(path, _unset) ? this.path : path as String?,
      direct: identical(direct, _unset)
          ? this.direct
          : direct as DirectAddress?,
      privateEndpoints: privateEndpoints ?? this.privateEndpoints,
      favorite: favorite ?? this.favorite,
      category: identical(category, _unset)
          ? this.category
          : category as String?,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'integration': integrationSlug,
    'displayName': displayName,
    'slug': slug,
    'hostId': hostId,
    if (urlOverride != null) 'urlOverride': urlOverride,
    if (customDomain != null) 'customDomain': customDomain,
    if (subdomain != null) 'subdomain': subdomain,
    if (path != null) 'path': path,
    if (direct != null) 'direct': direct!.toJson(),
    'privateEndpoints': [for (final e in privateEndpoints) e.toJson()],
    'favorite': favorite,
    if (category != null) 'category': category,
    if (lastOpenedAt != null)
      'lastOpenedAt': lastOpenedAt!.toUtc().toIso8601String(),
  };

  /// Parses untrusted JSON. Returns null when required fields are missing;
  /// drops invalid optional fields instead of failing.
  static ServiceInstance? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final integration = json['integration'];
    final slug = json['slug'];
    if (id is! String || id.isEmpty) return null;
    if (integration is! String || integration.isEmpty) return null;
    if (slug is! String || slug.isEmpty) return null;
    String? str(String k) {
      final v = json[k];
      return v is String && v.trim().isNotEmpty ? v : null;
    }

    final endpoints = json['privateEndpoints'];
    return ServiceInstance(
      id: id,
      integrationSlug: integration,
      displayName: str('displayName') ?? slug,
      slug: slug,
      hostId: str('hostId') ?? 'default',
      urlOverride: str('urlOverride'),
      customDomain: str('customDomain'),
      subdomain: str('subdomain'),
      path: str('path'),
      direct: DirectAddress.fromJson(json['direct']),
      privateEndpoints: endpoints is List
          ? endpoints
                .map(PrivateEndpoint.fromJson)
                .whereType<PrivateEndpoint>()
                .toList()
          : const [],
      favorite: json['favorite'] == true,
      category: str('category'),
      lastOpenedAt: switch (json['lastOpenedAt']) {
        final String s => DateTime.tryParse(s),
        _ => null,
      },
    );
  }
}
