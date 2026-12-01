import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/timeline.dart';
import 'package:nexus_pulse/domain/url_settings.dart';
import 'package:nexus_pulse/state/providers.dart';
import 'package:nexus_pulse/state/timeline.dart';

void main() {
  test('check all records outages and recoveries, and they persist', () async {
    final store = InMemoryStore();
    final timelineStore = InMemoryStore();
    await ConfigRepository(store).save(
      AppConfig(
        url: const UrlSettings(baseDomain: 'example.com'),
        instances: const [
          ServiceInstance(
            id: 'qui',
            integrationSlug: 'qui',
            displayName: 'QUI',
            slug: 'qui',
          ),
        ],
      ),
    );
    var up = true;
    final c = ProviderContainer(
      overrides: [
        configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
        timelineStoreProvider.overrideWithValue(timelineStore),
        rawHttpClientProvider.overrideWithValue(
          MockClient(
            (_) async => up
                ? http.Response('ok', 200)
                : throw http.ClientException('down'),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    final checks = c.read(healthChecksProvider.notifier);
    await checks.checkAll();
    expect(
      c.read(timelineProvider),
      isEmpty,
      reason: 'first observation up records nothing',
    );
    up = false;
    await checks.checkAll();
    await checks.checkAll();
    up = true;
    await checks.checkAll();
    expect(c.read(timelineProvider).map((e) => e.kind), [
      EventKind.serviceUp,
      EventKind.serviceDown,
    ]);

    final c2 = ProviderContainer(
      overrides: [timelineStoreProvider.overrideWithValue(timelineStore)],
    );
    addTearDown(c2.dispose);
    await c2.read(timelineProvider.notifier).load();
    expect(c2.read(timelineProvider).length, 2);
  });
}
