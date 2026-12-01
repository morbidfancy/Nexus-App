import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/monitoring/agent_client.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/data/metrics_cache.dart';
import 'package:nexus_pulse/data/secret_store.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/state/providers.dart';

import '../support/fixtures.dart';

final token = 'k' * 40;

void main() {
  late InMemoryStore store;
  late InMemorySecretStore secrets;
  late bool agentUp;

  ProviderContainer make() {
    final c = ProviderContainer(
      overrides: [
        configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
        metricsCacheProvider.overrideWithValue(MetricsCache(store)),
        secretStoreProvider.overrideWithValue(secrets),
        clockProvider.overrideWithValue(
          () => DateTime.utc(2026, 12, 1, 10, 0, 5),
        ),
        httpClientProvider.overrideWithValue(
          ReadOnlyClient(
            MockClient((r) async {
              if (!agentUp) throw http.ClientException('refused');
              return r.headers['Authorization'] == 'Bearer $token'
                  ? http.Response(jsonEncode(sampleSnapshot().toJson()), 200)
                  : http.Response('', 401);
            }),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    store = InMemoryStore();
    secrets = InMemorySecretStore();
    agentUp = true;
  });

  test('adding a host stores the token only in secure storage', () async {
    final c = make();
    final host = await c
        .read(configProvider.notifier)
        .addHost(
          name: 'Nexus',
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:9465',
          token: token,
        );
    expect(host.id, 'nexus');
    expect(secrets.data['nexus.${MonitoredHost.tokenSecret}'], token);
    expect(store.data.values.join(), isNot(contains(token)));
  });

  test('refresh fetches, caches, and keeps the last reading when the agent goes away', () async {
    final c = make();
    final host = await c
        .read(configProvider.notifier)
        .addHost(
          name: 'Nexus',
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:9465',
          token: token,
        );
    final metrics = c.read(hostMetricsProvider.notifier);
    await metrics.refresh(host);
    var s = c.read(hostMetricsProvider)['nexus']!;
    expect(s.snapshot!.cpu.cores.valueOrNull, 8);
    expect(s.error, isNull);
    expect(await MetricsCache(store).load('nexus'), isNotNull);

    agentUp = false;
    await metrics.refresh(host);
    s = c.read(hostMetricsProvider)['nexus']!;
    expect(s.snapshot, isNotNull, reason: 'last reading is kept');
    expect(s.error!.kind, AgentErrorKind.unreachable);
  });

  test('cached readings load as cached after a restart', () async {
    final c1 = make();
    final host = await c1
        .read(configProvider.notifier)
        .addHost(
          name: 'Nexus',
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:9465',
          token: token,
        );
    await c1.read(hostMetricsProvider.notifier).refresh(host);

    final c2 = make();
    await c2.read(hostMetricsProvider.notifier).loadCache();
    final s = c2.read(hostMetricsProvider)['nexus']!;
    expect(s.fromCache, isTrue);
    expect(s.snapshot!.host.hostname.valueOrNull, 'nexus');
  });

  test('a wrong token is reported, not retried with anything else', () async {
    final c = make();
    final host = await c
        .read(configProvider.notifier)
        .addHost(
          name: 'Nexus',
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:9465',
          token: 'w' * 40,
        );
    await c.read(hostMetricsProvider.notifier).refresh(host);
    expect(
      c.read(hostMetricsProvider)['nexus']!.error!.kind,
      AgentErrorKind.unauthorized,
    );
  });

  test('removing a host deletes its token and cache', () async {
    final c = make();
    final host = await c
        .read(configProvider.notifier)
        .addHost(
          name: 'Nexus',
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:9465',
          token: token,
        );
    await c.read(hostMetricsProvider.notifier).refresh(host);
    await c.read(configProvider.notifier).removeHost('nexus');
    expect(secrets.data, isEmpty);
    expect(await MetricsCache(store).load('nexus'), isNull);
    expect(c.read(configProvider).requireValue.hosts, isEmpty);
  });

  test('hosts survive a save and reload', () async {
    final c = make();
    await c
        .read(configProvider.notifier)
        .addHost(
          name: 'Nexus',
          kind: NetworkKind.lan,
          url: 'http://192.168.1.5:9465',
          token: token,
        );
    final loaded = await ConfigRepository(store).load();
    expect(loaded.hosts.single.kind, NetworkKind.lan);
    expect(loaded.hosts.single.url, 'http://192.168.1.5:9465');
  });
}
