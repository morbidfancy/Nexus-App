import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/catalog.dart';
import 'package:nexus_pulse/domain/instance_factory.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

final registry = IntegrationRegistry(builtinIntegrations);
const settings = UrlSettings(baseDomain: 'example.com');
ServiceInstance add(String slug, [List<String> ids = const []]) =>
    newInstanceOf(registry.lookup(slug)!, ids);

void main() {
  group('categories', () {
    test('custom category overrides the integration category', () {
      final radarr = add('radarr');
      expect(effectiveCategory(radarr, registry.lookup('radarr')), 'Media');
      expect(
        effectiveCategory(
          radarr.copyWith(category: 'Movies'),
          registry.lookup('radarr'),
        ),
        'Movies',
      );
      expect(effectiveCategory(newCustomInstance('X', [])!, null), 'Other');
    });

    test('known categories list built-ins first, then custom ones sorted', () {
      final cats = knownCategories([
        add('radarr').copyWith(category: 'Zeta'),
        add('sonarr').copyWith(category: 'Alpha'),
        add('qui').copyWith(category: 'Media'),
      ]);
      expect(cats.take(IntegrationCategory.values.length), [
        for (final c in IntegrationCategory.values) c.label,
      ]);
      expect(cats.skip(IntegrationCategory.values.length), ['Alpha', 'Zeta']);
    });
  });

  test('recent instances are newest first and limited', () {
    final t = DateTime.utc(2026, 1, 1);
    final list = [
      for (var n = 0; n < 7; n++)
        add('radarr', [
          for (var k = 0; k < n; k++) k == 0 ? 'radarr' : 'radarr-${k + 1}',
        ]).copyWith(lastOpenedAt: t.add(Duration(minutes: n))),
      add('qui'),
    ];
    final recent = recentInstances(list);
    expect(recent.length, 5);
    expect(recent.first.lastOpenedAt, t.add(const Duration(minutes: 6)));
    expect(recent.any((i) => i.integrationSlug == 'qui'), isFalse);
  });

  group('catalog filter', () {
    final radarr = registry.lookup('radarr')!;
    final wireguard = registry.lookup('wireguard')!;

    test('matches by name, slug or description', () {
      expect(
        const CatalogFilter(query: 'movie').matches(radarr, addedCount: 0),
        isTrue,
      );
      expect(
        const CatalogFilter(query: 'RADARR').matches(radarr, addedCount: 0),
        isTrue,
      );
      expect(
        const CatalogFilter(query: 'nope').matches(radarr, addedCount: 0),
        isFalse,
      );
    });

    test('filters by category, support level and added', () {
      expect(
        const CatalogFilter(categories: {IntegrationCategory.connectivity})
            .matches(radarr, addedCount: 0),
        isFalse,
      );
      expect(
        const CatalogFilter(types: {IntegrationType.link})
            .matches(wireguard, addedCount: 0),
        isTrue,
      );
      expect(
        const CatalogFilter(onlyAdded: true).matches(radarr, addedCount: 0),
        isFalse,
      );
      expect(
        const CatalogFilter(onlyAdded: true).matches(radarr, addedCount: 2),
        isTrue,
      );
      expect(const CatalogFilter().isActive, isFalse);
    });
  });

  group('duplicate detection', () {
    test('same integration resolving to the same route is a duplicate', () {
      final a = add('radarr');
      final b = add('radarr', [a.id]);
      final d = findDuplicates(b, [a], settings);
      expect(d.single.other.id, a.id);
      expect(d.single.reason, contains('https://radarr.example.com/'));
    });

    test('same integration on different routes is not a duplicate', () {
      final a = add('radarr');
      final b = add('radarr', [a.id]).copyWith(subdomain: 'radarr4k');
      expect(findDuplicates(b, [a], settings), isEmpty);
    });

    test('shared explicit URLs are duplicates across integrations', () {
      final a = add('qui')
          .copyWith(urlOverride: 'https://Torrents.example.org/');
      final b = newCustomInstance(
        'Torrents',
        [],
      )!.copyWith(urlOverride: 'https://torrents.example.org');
      expect(
        findDuplicates(b, [a], settings).single.reason,
        contains('torrents.example.org'),
      );

      final c = add('sonarr').copyWith(
        privateEndpoints: const [
          PrivateEndpoint(kind: NetworkKind.lan, url: 'http://10.0.0.5:8989'),
        ],
      );
      final e = newCustomInstance(
        'Other',
        [],
      )!.copyWith(direct: const DirectAddress(host: '10.0.0.5', port: 8989));
      expect(findDuplicates(e, [c], settings), isNotEmpty);
    });

    test('different unconfigured services are never duplicates', () {
      expect(findDuplicates(add('radarr'), [add('sonarr')], settings), isEmpty);
      expect(
        findDuplicates(add('radarr'), [add('sonarr')], const UrlSettings()),
        isEmpty,
      );
    });

    test('an instance is not its own duplicate', () {
      final a = add('radarr');
      expect(findDuplicates(a, [a], settings), isEmpty);
    });
  });

  test('category and last opened survive serialization', () {
    final i = add('radarr').copyWith(
      category: 'Movies',
      lastOpenedAt: DateTime.utc(2026, 11, 30, 12),
    );
    final back = ServiceInstance.fromJson(i.toJson())!;
    expect(back.category, 'Movies');
    expect(back.lastOpenedAt, DateTime.utc(2026, 11, 30, 12));
    expect(
      ServiceInstance.fromJson({...i.toJson(), 'lastOpenedAt': 'garbage'})!
          .lastOpenedAt,
      isNull,
    );
  });
}
