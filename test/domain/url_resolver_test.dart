import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/instance_factory.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

const resolver = UrlResolver();
const settings = UrlSettings(baseDomain: 'example.com');
final registry = IntegrationRegistry(builtinIntegrations);

ServiceInstance add(String slug) => newInstanceOf(registry.lookup(slug)!, []);

Uri route(ServiceInstance i, [UrlSettings s = settings]) {
  final r = resolver.resolve(
    i,
    s,
    const TraefikRoute(),
    integration: registry.lookup(i.integrationSlug),
  );
  return (r as ResolvedUrl).uri;
}

void main() {
  group('acceptance criteria', () {
    test('a newly added QUI service defaults to https://qui.{base domain}', () {
      expect(route(add('qui')).toString(), 'https://qui.example.com/');
    });

    test('a newly added service uses its normalized slug', () {
      final custom = newCustomInstance('My Media Server!', [])!;
      expect(custom.slug, 'my-media-server');
      expect(route(custom).toString(), 'https://my-media-server.example.com/');
      expect(route(add('uptime-kuma')).host, 'uptime-kuma.example.com');
    });

    test('custom paths override the default path', () {
      final i = add('jellyfin').copyWith(path: '/web');
      expect(route(i).toString(), 'https://jellyfin.example.com/web');
      expect(
        route(add('jellyfin'), settings.copyWith(defaultPath: '/home')).path,
        '/home',
      );
    });

    test('a custom domain overrides the default domain', () {
      final i = add('jellyfin').copyWith(customDomain: 'media.example.net');
      final r =
          resolver.resolve(i, settings, const TraefikRoute()) as ResolvedUrl;
      expect(r.uri.toString(), 'https://media.example.net/');
      expect(r.source, UrlSource.customDomain);
    });

    test('custom domain combines with a subdomain', () {
      final i = add('immich')
          .copyWith(customDomain: 'example.net', subdomain: 'photos');
      expect(route(i).host, 'photos.example.net');
    });

    test('direct IP and port remain available as an explicit alternative', () {
      final i = add(
        'radarr',
      ).copyWith(direct: const DirectAddress(host: '192.168.1.20', port: 7878));
      final direct = resolver.resolve(i, settings, const DirectConnection());
      expect(
        (direct as ResolvedUrl).uri.toString(),
        'http://192.168.1.20:7878/',
      );
      expect(direct.source, UrlSource.direct);
      // Configuring a direct address does not change the default route.
      expect(route(i).toString(), 'https://radarr.example.com/');
    });

    test('generated URLs are never verified until checked', () {
      final r = resolver.resolve(
        add('qui'),
        settings,
        const TraefikRoute(),
      ) as ResolvedUrl;
      expect(r.isGenerated, isTrue);
      expect(urlState(r, null), UrlState.generated);
      expect(
        urlState(r, const Reachable(latency: Duration.zero, detail: '')),
        UrlState.reachable,
      );
      expect(
        urlState(
          r,
          const NeedsSignIn(provider: 'Authentik', latency: Duration.zero),
        ),
        UrlState.reachable,
      );
      expect(urlState(r, const Unavailable('x')), UrlState.unavailable);
      expect(
        urlState(r, const Verified(latency: Duration.zero)),
        UrlState.verified,
      );
    });
  });

  group('precedence', () {
    test('1. service URL override beats everything', () {
      final i = add('qui').copyWith(
        urlOverride: 'https://torrents.example.org/qui',
        customDomain: 'example.net',
        subdomain: 'x',
        path: '/ignored',
      );
      final r =
          resolver.resolve(i, settings, const TraefikRoute()) as ResolvedUrl;
      expect(r.uri.toString(), 'https://torrents.example.org/qui');
      expect(r.source, UrlSource.serviceOverride);
      expect(urlState(r, null), UrlState.configured);
    });

    test(
      'instance subdomain beats a profile subdomain, which beats the slug',
      () {
        const withProfile = UrlSettings(
          baseDomain: 'example.com',
          subdomainOverrides: {'immich': 'photos'},
        );
        final r = resolver.resolve(
          add('immich'),
          withProfile,
          const TraefikRoute(),
        ) as ResolvedUrl;
        expect(r.uri.host, 'photos.example.com');
        expect(r.source, UrlSource.profileSubdomain);
        expect(urlState(r, null), UrlState.configured);

        final mine = add('immich').copyWith(subdomain: 'pics');
        expect(route(mine, withProfile).host, 'pics.example.com');
      },
    );

    test('invalid override is reported, not silently replaced', () {
      final i = add('qui').copyWith(urlOverride: 'ftp://nope');
      expect(
        resolver.resolve(i, settings, const TraefikRoute()),
        isA<NotResolvable>(),
      );
    });

    test('no base domain means no generated URL', () {
      expect(
        resolver.resolve(add('qui'), const UrlSettings(), const TraefikRoute()),
        isA<NotResolvable>(),
      );
    });

    test('services without a web UI get no generated route', () {
      final i = add('wireguard');
      expect(
        resolver.resolve(
          i,
          settings,
          const TraefikRoute(),
          integration: registry.lookup('wireguard'),
        ),
        isA<NotResolvable>(),
      );
    });

    test('protocol setting applies to generated URLs', () {
      expect(
        route(add('qui'), settings.copyWith(protocol: 'http')).scheme,
        'http',
      );
    });
  });

  group('private endpoints and fallback', () {
    final i = add('radarr').copyWith(
      privateEndpoints: const [
        PrivateEndpoint(
          kind: NetworkKind.tailscale,
          url: 'http://nexus.tailnet.example:7878',
          priority: 1,
        ),
        PrivateEndpoint(
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:7878',
        ),
        PrivateEndpoint(kind: NetworkKind.lan, url: 'http://192.168.1.20:7878'),
      ],
    );

    test('selected private kind uses its highest-priority endpoint', () {
      final r = resolver.resolve(
        i,
        settings,
        const PrivateConnection(NetworkKind.tailscale),
      );
      expect((r as ResolvedUrl).uri.host, '100.64.0.5');
      expect(r.mayBePublic, isFalse);
    });

    test('missing private endpoint never falls back to the public route', () {
      final r = resolver.resolve(
        i,
        settings,
        const PrivateConnection(NetworkKind.wireguard),
      );
      expect(r, isA<NotResolvable>());
    });

    test('candidates follow the preference and never add unlisted routes', () {
      final privateOnly = resolver.candidates(i, settings, const [
        PrivateConnection(NetworkKind.wireguard),
        PrivateConnection(NetworkKind.tailscale),
        PrivateConnection(NetworkKind.lan),
      ]);
      expect(privateOnly.map((u) => u.uri.host), [
        '100.64.0.5',
        '192.168.1.20',
      ]);
      expect(privateOnly.any((u) => u.mayBePublic), isFalse);

      final withRoute = resolver.candidates(i, settings, const [
        PrivateConnection(NetworkKind.lan),
        TraefikRoute(),
      ]);
      expect(withRoute.last.uri.host, 'radarr.example.com');
    });
  });

  test(
    'two instances of one integration get unique ids but share the slug',
    () {
      final a = newInstanceOf(registry.lookup('radarr')!, []);
      final b = newInstanceOf(registry.lookup('radarr')!, [a.id]);
      expect(a.id, 'radarr');
      expect(b.id, 'radarr-2');
      expect(b.slug, 'radarr');
    },
  );
}
