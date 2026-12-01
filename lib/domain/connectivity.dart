import '../core/health/health_result.dart';
import 'freshness.dart';
import 'integration.dart';
import 'profile.dart';
import 'service_instance.dart';
import 'url_resolver.dart';
import 'url_settings.dart';

/// Addresses for an instance under a profile, in the profile's order. Only
/// connectivities the profile lists are included, so there is never a silent
/// fallback to the public route.
List<ResolvedUrl> profileCandidates(
  ServiceInstance instance,
  UrlSettings settings,
  NexusProfile profile, {
  IntegrationDefinition? integration,
  UrlResolver resolver = const UrlResolver(),
}) => resolver.candidates(
  instance,
  settings,
  profile.order,
  integration: integration,
);

bool isUp(HealthResult? r) =>
    r is Verified || r is Reachable || r is NeedsSignIn;

Duration? latencyOf(HealthResult? r) => switch (r) {
  Verified(:final latency) => latency,
  Reachable(:final latency) => latency,
  NeedsSignIn(:final latency) => latency,
  _ => null,
};

/// Which address to use for an instance right now.
class EndpointChoice {
  const EndpointChoice({
    required this.url,
    required this.index,
    required this.confirmed,
    required this.usesPublicRoute,
  });

  final ResolvedUrl url;

  /// Position in the profile's candidate list; above 0 means a fallback.
  final int index;

  /// True when the last check of this address succeeded.
  final bool confirmed;

  /// True when the Traefik route is used although the instance has private
  /// or direct endpoints, so the user can see the fallback.
  final bool usesPublicRoute;

  bool get isFallback => index > 0;
}

/// The first candidate whose last check succeeded; otherwise the first
/// candidate (unconfirmed). Null when the profile allows no address.
EndpointChoice? chooseEndpoint(
  ServiceInstance instance,
  List<ResolvedUrl> candidates,
  Map<Uri, CheckRecord> checks,
) {
  if (candidates.isEmpty) return null;
  var index = candidates.indexWhere((c) => isUp(checks[c.checkKey]?.result));
  final confirmed = index >= 0;
  if (!confirmed) index = 0;
  final url = candidates[index];
  final hasPrivate =
      instance.privateEndpoints.isNotEmpty || instance.direct != null;
  final isRoute =
      url.source != UrlSource.private &&
      url.source != UrlSource.direct &&
      url.source != UrlSource.routeVia;
  return EndpointChoice(
    url: url,
    index: index,
    confirmed: confirmed,
    usesPublicRoute: isRoute && hasPrivate,
  );
}

/// Reachability and latency for one connectivity kind across services.
class ConnectivityStats {
  ConnectivityStats(this.connectivity);
  final Connectivity connectivity;
  int endpoints = 0;
  int checked = 0;
  int reachable = 0;
  final List<Duration> latencies = [];

  Duration? get medianLatency {
    if (latencies.isEmpty) return null;
    final sorted = [...latencies]..sort();
    return sorted[sorted.length ~/ 2];
  }
}

List<ConnectivityStats> connectivityStats({
  required List<ServiceInstance> instances,
  required UrlSettings settings,
  required NexusProfile profile,
  required Map<Uri, CheckRecord> checks,
  required IntegrationDefinition? Function(String slug) lookup,
  UrlResolver resolver = const UrlResolver(),
}) {
  final stats = [for (final c in profile.order) ConnectivityStats(c)];
  for (final i in instances) {
    for (final s in stats) {
      final r = resolver.resolve(
        i,
        settings,
        s.connectivity,
        integration: lookup(i.integrationSlug),
      );
      if (r is! ResolvedUrl) continue;
      s.endpoints++;
      final result = checks[r.checkKey]?.result;
      if (result == null) continue;
      s.checked++;
      if (isUp(result)) {
        s.reachable++;
        if (latencyOf(result) case final l?) s.latencies.add(l);
      }
    }
  }
  return stats;
}
