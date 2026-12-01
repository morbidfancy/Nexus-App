import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/discovery.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

final registry = IntegrationRegistry(builtinIntegrations);
const settings = UrlSettings(baseDomain: 'example.com');

ContainerInfo container(String name, String image, List<String> hosts) =>
    ContainerInfo(
      name: name,
      image: image,
      state: 'running',
      status: 'Up',
      health: const Unsupported('none'),
      composeProject: null,
      cpuPercent: const Unsupported('none'),
      memoryBytes: const Unsupported('none'),
      memoryLimitBytes: const Unsupported('none'),
      restartCount: const Unsupported('none'),
      routeHosts: hosts,
    );

List<DiscoveredService> discover(
  List<ContainerInfo> containers, [
  List<ServiceInstance> instances = const [],
]) => discoverServices(
  containersByHost: {'nexus': containers},
  instances: instances,
  settings: settings,
  registry: registry,
);

void main() {
  test('matches integrations by image, alias and name', () {
    String? slug(String name, String image) => matchIntegration(
      container(name, image, const []),
      'x.example.com',
      registry,
    )?.slug;
    expect(slug('media-1', 'lscr.io/linuxserver/radarr:latest'), 'radarr');
    expect(slug('requests', 'fallenbagel/jellyseerr:2'), 'seerr');
    expect(slug('auth', 'ghcr.io/goauthentik/server:2025.10'), 'authentik');
    expect(slug('dns', 'technitium/dns-server'), 'technitium');
    expect(
      slug('immich_server', 'ghcr.io/immich-app/immich-server:v2'),
      'immich',
    );
    expect(slug('grafana', 'grafana/grafana'), isNull);
  });

  test('generated address, subdomain or override as needed', () {
    final found = discover([
      container('radarr', 'linuxserver/radarr', ['radarr.example.com']),
      container('immich', 'immich-app/immich-server', ['photos.example.com']),
      container('grafana', 'grafana/grafana', ['grafana.other.org']),
    ]);
    final byHost = {for (final d in found) d.routeHost: d};
    final radarr = byHost['radarr.example.com']!.proposed;
    expect(radarr.subdomain, isNull);
    expect(radarr.urlOverride, isNull);
    expect(byHost['photos.example.com']!.proposed.subdomain, 'photos');
    final grafana = byHost['grafana.other.org']!;
    expect(grafana.integration, isNull);
    expect(grafana.proposed.integrationSlug, 'custom');
    expect(grafana.proposed.urlOverride, 'https://grafana.other.org');
    expect(found.every((d) => d.isNew), isTrue);
  });

  test('marks services that are already added', () {
    const existing = ServiceInstance(
      id: 'photos',
      integrationSlug: 'immich',
      displayName: 'Photos',
      slug: 'immich',
      subdomain: 'photos',
    );
    final found = discover(
      [
        container('immich', 'immich-app/immich-server', ['photos.example.com']),
        container('radarr', 'linuxserver/radarr', ['radarr.example.com']),
      ],
      [existing],
    );
    expect(found.first.routeHost, 'radarr.example.com');
    expect(found.first.isNew, isTrue);
    expect(found.last.existing!.id, 'photos');
  });

  test('proposed ids are unique and each host appears once', () {
    final found = discover([
      container('radarr', 'linuxserver/radarr', ['radarr.example.com']),
      container('radarr-4k', 'linuxserver/radarr', [
        'radarr4k.example.com',
        'radarr.example.com',
      ]),
    ]);
    expect(found.length, 2);
    expect(found.map((d) => d.proposed.id).toSet().length, 2);
  });
}
