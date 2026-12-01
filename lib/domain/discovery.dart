import 'package:pulse_metrics/pulse_metrics.dart';

import 'catalog.dart';
import 'instance_factory.dart';
import 'integration.dart';
import 'service_instance.dart';
import 'slug.dart';
import 'url_resolver.dart';
import 'url_settings.dart';

/// Image and container names that differ from the integration slug.
const _aliases = {
  'jellyseerr': 'seerr',
  'overseerr': 'seerr',
  'goauthentik': 'authentik',
  'dns-server': 'technitium',
  'homarr-labs': 'homarr',
  'getarcaneapp': 'arcane',
  'komodo-core': 'komodo',
  'immich-server': 'immich',
  'louislam': 'uptime-kuma',
  'fosrl': 'pangolin',
};

/// A service found in a container's Traefik router rule.
class DiscoveredService {
  const DiscoveredService({
    required this.routeHost,
    required this.container,
    required this.monitoredHostName,
    required this.integration,
    required this.proposed,
    required this.existing,
  });

  /// Host name from the router rule, for example `grafana.example.com`.
  final String routeHost;
  final ContainerInfo container;

  /// Name of the monitored host the container runs on.
  final String monitoredHostName;

  /// Matched catalog integration; null for a custom service.
  final IntegrationDefinition? integration;

  /// The instance that "Add" would create. Nothing is added until the user
  /// confirms.
  final ServiceInstance proposed;

  /// An existing instance that already covers this address, if any.
  final ServiceInstance? existing;

  bool get isNew => existing == null;
}

/// The catalog integration matching a container, from its image and name.
IntegrationDefinition? matchIntegration(
  ContainerInfo container,
  String routeHost,
  IntegrationRegistry registry,
) {
  final repo = container.image.split('@').first;
  final segments = repo.split('/');
  final last = segments.last.split(':').first;
  final candidates = <String>[
    last,
    container.name,
    routeHost.split('.').first,
    ...segments.take(segments.length - 1),
  ];
  for (final raw in candidates) {
    final name = raw.toLowerCase();
    for (final token in [name, ...name.split(RegExp('[-_.]'))]) {
      final slug = _aliases[token] ?? token;
      final def = registry.lookup(slug);
      if (def != null) return def;
    }
  }
  return null;
}

/// Services found in the Traefik labels of [containers], grouped per
/// monitored host name. Each router host name becomes one entry.
///
/// Discovery only reads: it never adds, changes or deploys anything.
List<DiscoveredService> discoverServices({
  required Map<String, List<ContainerInfo>> containersByHost,
  required List<ServiceInstance> instances,
  required UrlSettings settings,
  required IntegrationRegistry registry,
  UrlResolver resolver = const UrlResolver(),
}) {
  final out = <DiscoveredService>[];
  final seenHosts = <String>{};
  final ids = instances.map((i) => i.id).toList();
  for (final MapEntry(key: hostName, value: containers)
      in containersByHost.entries) {
    for (final container in containers) {
      for (final routeHost in container.routeHosts) {
        if (!seenHosts.add(routeHost)) continue;
        final def = matchIntegration(container, routeHost, registry);
        final base = def != null
            ? newInstanceOf(def, ids)
            : newCustomInstance(container.name, ids);
        if (base == null) continue;
        final proposed = _withAddress(base, routeHost, settings, def, resolver);
        ids.add(proposed.id);
        out.add(
          DiscoveredService(
            routeHost: routeHost,
            container: container,
            monitoredHostName: hostName,
            integration: def,
            proposed: proposed,
            existing: _existingFor(
              proposed,
              routeHost,
              instances,
              settings,
              registry,
              resolver,
            ),
          ),
        );
      }
    }
  }
  out.sort((a, b) {
    if (a.isNew != b.isNew) return a.isNew ? -1 : 1;
    return a.routeHost.compareTo(b.routeHost);
  });
  return out;
}

/// Points [instance] at [routeHost]: a subdomain when the name is under the
/// base domain (unless the generated address already matches), otherwise a
/// URL override.
ServiceInstance _withAddress(
  ServiceInstance instance,
  String routeHost,
  UrlSettings settings,
  IntegrationDefinition? def,
  UrlResolver resolver,
) {
  final generated = resolver.resolve(
    instance,
    settings,
    const TraefikRoute(),
    integration: def,
  );
  if (generated is ResolvedUrl && generated.uri.host == routeHost) {
    return instance;
  }
  final base = settings.baseDomain;
  if (base != null && routeHost.endsWith('.$base')) {
    final label = routeHost.substring(0, routeHost.length - base.length - 1);
    if (isValidSubdomain(label)) return instance.copyWith(subdomain: label);
  }
  return instance.copyWith(urlOverride: '${settings.protocol}://$routeHost');
}

ServiceInstance? _existingFor(
  ServiceInstance proposed,
  String routeHost,
  List<ServiceInstance> instances,
  UrlSettings settings,
  IntegrationRegistry registry,
  UrlResolver resolver,
) {
  for (final i in instances) {
    final r = resolver.resolve(
      i,
      settings,
      const TraefikRoute(),
      integration: registry.lookup(i.integrationSlug),
    );
    if (r is ResolvedUrl && r.uri.host == routeHost) return i;
  }
  final dupes = findDuplicates(proposed, instances, settings);
  return dupes.isEmpty ? null : dupes.first.other;
}
