import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';
import 'package:nexus_pulse/state/providers.dart';

void main() {
  test(
    'check all probes each checkable route once, without credentials',
    () async {
      final seen = <Uri>[];
      final client = ReadOnlyClient(
        MockClient((r) async {
          seen.add(r.url);
          expect(
            r.headers.keys.map((k) => k.toLowerCase()),
            isNot(anyOf(contains('authorization'), contains('x-api-key'))),
          );
          return http.Response(
            '{"version":"1"}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final store = InMemoryStore();
      await ConfigRepository(store).save(
        AppConfig(
          url: UrlSettings(baseDomain: 'example.com'),
          instances: [
            ServiceInstance(
              id: 'radarr',
              integrationSlug: 'radarr',
              displayName: 'Radarr',
              slug: 'radarr',
            ),
            ServiceInstance(
              id: 'qui',
              integrationSlug: 'qui',
              displayName: 'QUI',
              slug: 'qui',
            ),
            ServiceInstance(
              id: 'wireguard',
              integrationSlug: 'wireguard',
              displayName: 'WireGuard',
              slug: 'wireguard',
            ),
          ],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
          httpClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);

      await container.read(healthChecksProvider.notifier).checkAll();
      final results = container.read(healthChecksProvider);

      expect(seen.map((u) => u.toString()).toSet(), {
        'https://radarr.example.com/api/v3/system/status',
        'https://qui.example.com/',
      });
      expect(
        results[Uri.parse('https://radarr.example.com/')]?.result,
        isA<Verified>(),
      );
      expect(
        results[Uri.parse('https://qui.example.com/')]?.result,
        isA<Reachable>(),
      );
      expect(container.read(checkingProvider), isEmpty);
    },
  );
}
