import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/monitoring/agent_client.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/data/secret_store.dart';
import 'package:nexus_pulse/domain/dashboard.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/domain/profile.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';
import 'package:nexus_pulse/state/providers.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import '../support/fixtures.dart';

const hostId = '0123456789abcdef0123456789abcdef';

void main() {
  late InMemoryStore store;
  late InMemorySecretStore secrets;
  late List<Uri> requests;
  late Future<http.Response> Function(http.Request) handler;

  ProviderContainer make() {
    final c = ProviderContainer(
      overrides: [
        configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
        secretStoreProvider.overrideWithValue(secrets),
        clockProvider.overrideWithValue(
          () => DateTime.utc(2026, 12, 1, 10, 0, 5),
        ),
        rawHttpClientProvider.overrideWithValue(
          MockClient((r) {
            requests.add(r.url);
            return handler(r);
          }),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    store = InMemoryStore();
    secrets = InMemorySecretStore();
    requests = [];
    handler = (_) async => http.Response('', 404);
  });

  test('switching profile changes layout but never credentials', () async {
    final dashboard = DashboardPrefs.initial().duplicateActive('Travel layout');
    var profiles = ProfilePrefs.initial();
    profiles = profiles.replace(
      profiles.profiles[1].copyWith(dashboardLayoutId: dashboard.active.id),
    );
    await ConfigRepository(store).save(
      AppConfig(dashboard: dashboard.select('default'), profiles: profiles),
    );
    await secrets.write('radarr', 'apiKey', 'secret');
    final c = make();
    final before = Map.of(secrets.data);
    await c.read(configProvider.notifier).setActiveProfile('remote');
    final config = c.read(configProvider).requireValue;
    expect(config.profiles.active.id, 'remote');
    expect(config.dashboard.active.name, 'Travel layout');
    expect(secrets.data, before);
  });

  test(
    'check all falls back in profile order and stops at the first answer',
    () async {
      await ConfigRepository(store).save(
        AppConfig(
          url: const UrlSettings(baseDomain: 'example.com'),
          instances: const [
            ServiceInstance(
              id: 'qui',
              integrationSlug: 'qui',
              displayName: 'QUI',
              slug: 'qui',
              privateEndpoints: [
                PrivateEndpoint(
                  kind: NetworkKind.lan,
                  url: 'http://192.168.1.5:7476',
                ),
                PrivateEndpoint(
                  kind: NetworkKind.tailscale,
                  url: 'http://100.64.0.5:7476',
                ),
              ],
            ),
          ],
        ),
      );
      handler = (r) async => r.url.host == '192.168.1.5'
          ? throw http.ClientException('no route')
          : http.Response('ok', 200);
      final c = make();
      await c.read(healthChecksProvider.notifier).checkAll();
      expect(requests.map((u) => u.host), ['192.168.1.5', '100.64.0.5']);

      requests.clear();
      await c.read(configProvider.notifier).setActiveProfile('remote');
      handler = (_) async => throw http.ClientException('down');
      await c.read(healthChecksProvider.notifier).checkAll();
      expect(requests.map((u) => u.host), [
        '100.64.0.5',
      ], reason: 'Remote never tries LAN or the public route');
    },
  );

  test('a host on a network the profile excludes is not contacted', () async {
    await ConfigRepository(store).save(
      AppConfig(
        hosts: const [
          MonitoredHost(
            id: 'nexus',
            name: 'Nexus',
            kind: NetworkKind.lan,
            url: 'http://192.168.1.5:9465',
          ),
        ],
        profiles: ProfilePrefs.initial().select('remote'),
      ),
    );
    await secrets.write('nexus', MonitoredHost.tokenSecret, 'k' * 40);
    final c = make();
    final host = (await c.read(configProvider.future)).hosts.single;
    await c.read(hostMetricsProvider.notifier).refresh(host);
    expect(requests, isEmpty);
    expect(
      c.read(hostMetricsProvider)['nexus']!.error!.kind,
      AgentErrorKind.notInProfile,
    );
  });

  test('a paired host refuses readings from a different host', () async {
    final c = make();
    final link = PairingLink(
      agentUrl: Uri.parse('http://100.64.0.5:9465'),
      code: 'abcdefghijklmnopqrstuv',
      hostId: hostId,
      hostName: 'Nexus',
      expiresAt: DateTime.utc(2026, 12, 1, 11),
    );
    final host = await c
        .read(configProvider.notifier)
        .addPairedHost(
          link: link,
          result: PairingResult(
            deviceId: 'd1',
            token: 't' * 43,
            scopes: const {Scope.metrics},
            hostId: hostId,
          ),
          kind: NetworkKind.tailscale,
        );
    expect(host.hostId, hostId);
    expect(secrets.data['nexus.${MonitoredHost.tokenSecret}'], 't' * 43);
    expect(store.data.values.join(), isNot(contains('t' * 43)));

    handler = (_) async => http.Response(
      jsonEncode({...sampleSnapshot().toJson(), 'hostId': 'e' * 32}),
      200,
    );
    await c.read(hostMetricsProvider.notifier).refresh(host);
    final state = c.read(hostMetricsProvider)['nexus']!;
    expect(state.error!.kind, AgentErrorKind.identityMismatch);
    expect(state.snapshot, isNull);

    handler = (_) async => http.Response(
      jsonEncode({...sampleSnapshot().toJson(), 'hostId': hostId}),
      200,
    );
    await c.read(hostMetricsProvider.notifier).refresh(host);
    expect(c.read(hostMetricsProvider)['nexus']!.snapshot, isNotNull);
  });

  test('removing a paired host asks the agent to revoke this phone', () async {
    final c = make();
    final host = await c
        .read(configProvider.notifier)
        .addPairedHost(
          link: PairingLink(
            agentUrl: Uri.parse('http://100.64.0.5:9465'),
            code: 'abcdefghijklmnopqrstuv',
            hostId: hostId,
            hostName: 'Nexus',
            expiresAt: DateTime.utc(2026, 12, 1, 11),
          ),
          result: PairingResult(
            deviceId: 'd1',
            token: 't' * 43,
            scopes: const {Scope.metrics},
            hostId: hostId,
          ),
          kind: NetworkKind.tailscale,
        );
    handler = (r) async => r.url.path == '/v1/devices/self/revoke'
        ? http.Response('', 204)
        : http.Response('', 404);
    expect(await c.read(configProvider.notifier).removeHost(host.id), isTrue);
    expect(requests.single.path, '/v1/devices/self/revoke');
    expect(secrets.data, isEmpty);
  });
}
