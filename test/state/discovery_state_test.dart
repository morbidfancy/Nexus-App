import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/state/providers.dart';

void main() {
  test('adding discovered services keeps existing ones intact', () async {
    final store = InMemoryStore();
    const radarr = ServiceInstance(
      id: 'radarr',
      integrationSlug: 'radarr',
      displayName: 'Radarr',
      slug: 'radarr',
      subdomain: 'movies',
    );
    await ConfigRepository(store).save(AppConfig(instances: const [radarr]));
    final c = ProviderContainer(
      overrides: [
        configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
      ],
    );
    addTearDown(c.dispose);
    await c.read(configProvider.future);
    await c.read(configProvider.notifier).addDiscovered(const [
      ServiceInstance(
        id: 'radarr',
        integrationSlug: 'radarr',
        displayName: 'Radarr',
        slug: 'radarr',
        subdomain: 'radarr4k',
      ),
    ]);
    final instances = (await c.read(configProvider.future)).instances;
    expect(instances.map((i) => i.id), ['radarr', 'radarr-2']);
    expect(instances.first.subdomain, 'movies');
    expect(instances.last.subdomain, 'radarr4k');
  });
}
