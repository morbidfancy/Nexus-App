import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_codec.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

void main() {
  group('round trip', () {
    test('saves and loads instances and settings', () async {
      final repo = ConfigRepository(InMemoryStore());
      const config = AppConfig(
        url: UrlSettings(
          baseDomain: 'example.com',
          subdomainOverrides: {'immich': 'photos'},
        ),
        instances: [
          ServiceInstance(
            id: 'radarr',
            integrationSlug: 'radarr',
            displayName: 'Radarr',
            slug: 'radarr',
            urlOverride: 'https://movies.example.org',
            path: '/radarr',
            direct: DirectAddress(host: '10.0.0.5', port: 7878),
            privateEndpoints: [
              PrivateEndpoint(
                kind: NetworkKind.tailscale,
                url: 'http://100.64.0.5:7878',
              ),
            ],
            favorite: true,
          ),
        ],
      );
      await repo.save(config);
      final loaded = await repo.load();
      expect(loaded.url.baseDomain, 'example.com');
      expect(loaded.url.subdomainOverrides, {'immich': 'photos'});
      final i = loaded.instances.single;
      expect(i.urlOverride, 'https://movies.example.org');
      expect(i.path, '/radarr');
      expect(i.direct!.port, 7878);
      expect(i.privateEndpoints.single.kind, NetworkKind.tailscale);
      expect(i.favorite, isTrue);
    });
  });

  group('migration preserves user URLs', () {
    test('prototype config: remote URL becomes the override, local URL a LAN endpoint', () async {
      final store = InMemoryStore({
        ConfigRepository.legacyKey: jsonEncode({
          'state': {
            'services': {
              'radarr': {
                'enabled': true,
                'localUrl': '192.168.1.20:7878',
                'remoteUrl': 'https://movies.example.org/',
                'useRemote': false,
              },
              'sonarr': {'enabled': false, 'localUrl': '', 'remoteUrl': ''},
            },
          },
          'version': 1,
        }),
      });
      final config = await ConfigRepository(store).load();
      expect(config.instances.map((i) => i.id), ['radarr']);
      final radarr = config.instances.single;
      expect(radarr.urlOverride, 'https://movies.example.org');
      expect(radarr.privateEndpoints.single.url, 'http://192.168.1.20:7878');

      // The saved custom URL wins over any generated URL after migration.
      final r = const UrlResolver().resolve(
        radarr,
        const UrlSettings(baseDomain: 'example.com'),
        const TraefikRoute(),
      ) as ResolvedUrl;
      expect(r.uri.toString(), 'https://movies.example.org');
      expect(r.source, UrlSource.serviceOverride);
    });

    test('custom URLs survive a save/load cycle after migration', () async {
      final store = InMemoryStore({
        ConfigRepository.legacyKey: jsonEncode({
          'state': {
            'services': {
              'radarr': {
                'enabled': true,
                'remoteUrl': 'https://movies.example.org',
              },
            },
          },
        }),
      });
      final repo = ConfigRepository(store);
      await repo.save(await repo.load());
      expect(
        (await repo.load()).instances.single.urlOverride,
        'https://movies.example.org',
      );
    });

    test('a newer schema is refused and left untouched', () async {
      final raw = jsonEncode({
        'schemaVersion': currentSchemaVersion + 1,
        'instances': <Object>[],
      });
      final store = InMemoryStore({ConfigRepository.configKey: raw});
      await expectLater(
        ConfigRepository(store).load(),
        throwsA(isA<UnsupportedConfigVersion>()),
      );
      expect(store.data[ConfigRepository.configKey], raw);
    });

    test('unreadable data is backed up before defaults are used', () async {
      final store = InMemoryStore({ConfigRepository.configKey: '{not json'});
      final repo = ConfigRepository(
        store,
        clock: () => DateTime.fromMillisecondsSinceEpoch(42),
      );
      final config = await repo.load();
      expect(config.instances, isEmpty);
      expect(
        store.data['${ConfigRepository.configKey}.unreadable.42'],
        '{not json',
      );
    });

    test('invalid fields are dropped, valid ones kept', () {
      final config = decodeConfig({
        'schemaVersion': 1,
        'url': {
          'baseDomain': 'not a domain',
          'protocol': 'gopher',
          'subdomainOverrides': {'immich': 'Bad!'},
        },
        'instances': [
          {
            'id': 'qui',
            'integration': 'qui',
            'slug': 'qui',
            'direct': {'host': 'h', 'port': 99999},
          },
          {'id': 'qui', 'integration': 'qui', 'slug': 'qui'},
          {'nonsense': true},
          'x',
        ],
      });
      expect(config.url.baseDomain, isNull);
      expect(config.url.protocol, 'https');
      expect(config.url.subdomainOverrides, isEmpty);
      expect(config.instances.single.direct, isNull);
    });
  });
}
