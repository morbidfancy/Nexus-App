import '../core/health/health_result.dart';
import 'integration.dart';
import 'service_instance.dart';
import 'url_settings.dart';

/// Which kind of connection the user selected for reaching a service.
sealed class Connectivity {
  const Connectivity();
}

/// The browser route through Traefik (override → custom domain → generated).
class TraefikRoute extends Connectivity {
  const TraefikRoute();
  @override
  bool operator ==(Object other) => other is TraefikRoute;
  @override
  int get hashCode => 0;
}

/// The explicitly configured direct IP/host and port.
class DirectConnection extends Connectivity {
  const DirectConnection();
  @override
  bool operator ==(Object other) => other is DirectConnection;
  @override
  int get hashCode => 1;
}

/// The Traefik route (same URL, TLS name and Host header), but connected to
/// Traefik's address on a private network such as Tailscale. This reaches
/// services when their domain resolves somewhere unreachable, for example
/// through a VPN app's DNS.
class TraefikVia extends Connectivity {
  const TraefikVia(this.kind);
  final NetworkKind kind;
  @override
  bool operator ==(Object other) => other is TraefikVia && other.kind == kind;
  @override
  int get hashCode => kind.hashCode + 100;
}

/// A private-network endpoint of one kind (Tailscale, LAN, ...).
class PrivateConnection extends Connectivity {
  const PrivateConnection(this.kind);
  final NetworkKind kind;
  @override
  bool operator ==(Object other) =>
      other is PrivateConnection && other.kind == kind;
  @override
  int get hashCode => kind.hashCode + 2;
}

/// Where a resolved URL came from, in precedence order for the Traefik route.
enum UrlSource {
  /// 1. Explicit service-specific URL.
  serviceOverride,

  /// 2. Custom domain (and optional subdomain).
  customDomain,

  /// Subdomain set on the instance, used with the base domain.
  instanceSubdomain,

  /// Subdomain from an imported profile, used with the base domain.
  profileSubdomain,

  /// 3. Generated `{protocol}://{slug}.{baseDomain}`.
  generated,

  /// 5. Explicit direct IP/host and port.
  direct,

  /// 6. Selected private-network endpoint.
  private,

  /// The Traefik route connected to Traefik's private address.
  routeVia,
}

/// How much is known about a URL. Generated URLs are never shown as verified
/// until a check succeeds.
enum UrlState {
  generated('Generated'),
  configured('Configured'),
  verified('Verified'),
  reachable('Reachable'),
  unavailable('Unavailable');

  const UrlState(this.label);
  final String label;
}

sealed class Resolution {
  const Resolution();
}

class ResolvedUrl extends Resolution {
  const ResolvedUrl(this.uri, this.source, {this.connectTo});
  final Uri uri;
  final UrlSource source;

  /// When set (`host` or `host:port`), connect here instead of the address
  /// [uri]'s host resolves to, keeping [uri]'s host for TLS and HTTP.
  final String? connectTo;

  /// Key for check results. Distinct for the same URL reached another way;
  /// the fragment is never sent over the network.
  Uri get checkKey =>
      connectTo == null ? uri : uri.replace(fragment: 'via=$connectTo');

  bool get isGenerated => source == UrlSource.generated;

  /// The Traefik route may be public; private and direct endpoints are not
  /// assumed to be.
  bool get mayBePublic => switch (source) {
    UrlSource.direct || UrlSource.private || UrlSource.routeVia => false,
    _ => true,
  };

  @override
  bool operator ==(Object other) =>
      other is ResolvedUrl &&
      other.uri == uri &&
      other.source == source &&
      other.connectTo == connectTo;
  @override
  int get hashCode => Object.hash(uri, source, connectTo);
  @override
  String toString() =>
      'ResolvedUrl($uri, $source${connectTo == null ? '' : ' via $connectTo'})';
}

class NotResolvable extends Resolution {
  const NotResolvable(this.reason);
  final String reason;
  @override
  String toString() => 'NotResolvable($reason)';
}

/// The single place where service URLs are built. Screens and integrations
/// must call this instead of constructing hostnames themselves.
///
/// Resolution is pure: it never creates routes or DNS records and never
/// contacts the network.
class UrlResolver {
  const UrlResolver();

  Resolution resolve(
    ServiceInstance instance,
    UrlSettings settings,
    Connectivity connectivity, {
    IntegrationDefinition? integration,
  }) {
    return switch (connectivity) {
      TraefikRoute() => _route(instance, settings, integration),
      DirectConnection() => _direct(instance),
      PrivateConnection(:final kind) => _private(instance, kind),
      TraefikVia(:final kind) => _routeVia(
        instance,
        settings,
        integration,
        kind,
      ),
    };
  }

  /// Resolves each connectivity in [preference] order and returns only those
  /// that resolve. Connectivities not listed are never tried, so a failing
  /// private endpoint can never fall back to a public route unless the user
  /// put the route in the list.
  List<ResolvedUrl> candidates(
    ServiceInstance instance,
    UrlSettings settings,
    List<Connectivity> preference, {
    IntegrationDefinition? integration,
  }) {
    return [
      for (final c in preference)
        if (resolve(instance, settings, c, integration: integration)
            case final ResolvedUrl url)
          url,
    ];
  }

  Resolution _route(
    ServiceInstance instance,
    UrlSettings settings,
    IntegrationDefinition? integration,
  ) {
    final override = instance.urlOverride?.trim();
    if (override != null && override.isNotEmpty) {
      final uri = Uri.tryParse(override);
      if (uri == null || !_isHttp(uri) || uri.host.isEmpty) {
        return const NotResolvable(
          'The URL override is not a valid http(s) URL',
        );
      }
      return ResolvedUrl(uri, UrlSource.serviceOverride);
    }

    final path = _path(instance, settings);
    final customDomain = instance.customDomain?.trim();
    if (customDomain != null && customDomain.isNotEmpty) {
      final sub = instance.subdomain?.trim();
      final host = (sub != null && sub.isNotEmpty)
          ? '$sub.$customDomain'
          : customDomain;
      return ResolvedUrl(
        Uri(scheme: settings.protocol, host: host, path: path),
        UrlSource.customDomain,
      );
    }

    if (integration != null && !integration.hasWebUi) {
      return NotResolvable('${integration.name} has no web interface to route');
    }
    final base = settings.baseDomain;
    if (base == null) {
      return const NotResolvable(
        'No base domain set. Set one in Settings or import a profile.',
      );
    }

    final instanceSub = instance.subdomain?.trim();
    final profileSub = settings.subdomainOverrides[instance.integrationSlug];
    final (label, source) = (instanceSub != null && instanceSub.isNotEmpty)
        ? (instanceSub, UrlSource.instanceSubdomain)
        : profileSub != null
        ? (profileSub, UrlSource.profileSubdomain)
        : (instance.slug, UrlSource.generated);
    return ResolvedUrl(
      Uri(scheme: settings.protocol, host: '$label.$base', path: path),
      source,
    );
  }

  Resolution _routeVia(
    ServiceInstance instance,
    UrlSettings settings,
    IntegrationDefinition? integration,
    NetworkKind kind,
  ) {
    final address = settings.traefikAddresses[kind.name];
    if (address == null) {
      return NotResolvable(
        'No Traefik address on ${kind.label} set in Settings',
      );
    }
    final route = _route(instance, settings, integration);
    if (route is! ResolvedUrl) return route;
    if (route.source == UrlSource.serviceOverride) {
      return const NotResolvable(
        'Uses its own URL override, which may not go through Traefik',
      );
    }
    return ResolvedUrl(route.uri, UrlSource.routeVia, connectTo: address);
  }

  Resolution _direct(ServiceInstance instance) {
    final d = instance.direct;
    if (d == null) return const NotResolvable('No direct address configured');
    return ResolvedUrl(
      Uri(
        scheme: d.scheme,
        host: d.host,
        port: d.port,
        path: _normalizePath(instance.path ?? '/'),
      ),
      UrlSource.direct,
    );
  }

  Resolution _private(ServiceInstance instance, NetworkKind kind) {
    final matching =
        instance.privateEndpoints.where((e) => e.kind == kind).toList()
          ..sort((a, b) => a.priority.compareTo(b.priority));
    for (final e in matching) {
      final uri = Uri.tryParse(e.url.trim());
      if (uri != null && _isHttp(uri) && uri.host.isNotEmpty) {
        return ResolvedUrl(uri, UrlSource.private);
      }
    }
    return NotResolvable('No valid ${kind.label} endpoint configured');
  }

  String _path(ServiceInstance instance, UrlSettings settings) =>
      _normalizePath(instance.path ?? settings.defaultPath);

  static String _normalizePath(String p) {
    final trimmed = p.trim();
    if (trimmed.isEmpty) return '/';
    return trimmed.startsWith('/') ? trimmed : '/$trimmed';
  }

  static bool _isHttp(Uri u) => u.scheme == 'http' || u.scheme == 'https';
}

/// Combines where a URL came from with the latest check of that exact URL.
UrlState urlState(ResolvedUrl url, HealthResult? lastCheck) {
  return switch (lastCheck) {
    null => url.isGenerated ? UrlState.generated : UrlState.configured,
    Verified() => UrlState.verified,
    Reachable() || NeedsSignIn() => UrlState.reachable,
    Unavailable() || Unconfigured() => UrlState.unavailable,
  };
}
