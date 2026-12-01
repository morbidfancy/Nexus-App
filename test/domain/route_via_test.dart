import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/domain/profile.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

const qui = ServiceInstance(
  id: 'qui',
  integrationSlug: 'qui',
  displayName: 'QUI',
  slug: 'qui',
);
const settings = UrlSettings(
  baseDomain: 'example.com',
  traefikAddresses: {'tailscale': '100.64.0.5'},
);
const resolver = UrlResolver();

void main() {
  test('Traefik over Tailscale keeps the URL and connects to the address', () {
    final r = resolver.resolve(
      qui,
      settings,
      const TraefikVia(NetworkKind.tailscale),
    ) as ResolvedUrl;
    expect(r.uri.toString(), 'https://qui.example.com/');
    expect(r.connectTo, '100.64.0.5');
    expect(r.source, UrlSource.routeVia);
    expect(r.mayBePublic, isFalse);
    expect(r.checkKey, isNot(r.uri), reason: 'distinct check key');
    expect(r.checkKey.fragment, 'via=100.64.0.5');
  });

  test('not resolvable without an address, or for a URL override', () {
    expect(
      resolver.resolve(qui, settings, const TraefikVia(NetworkKind.lan)),
      isA<NotResolvable>(),
    );
    expect(
      resolver.resolve(
        qui.copyWith(urlOverride: 'https://elsewhere.example.org'),
        settings,
        const TraefikVia(NetworkKind.tailscale),
      ),
      isA<NotResolvable>(),
    );
  });

  test('profile keys round trip and old default profiles are upgraded', () {
    expect(
      connectivityFromKey(
        connectivityKey(const TraefikVia(NetworkKind.tailscale)),
      ),
      const TraefikVia(NetworkKind.tailscale),
    );
    final old = ProfilePrefs.fromJson(
      jsonDecode(
        jsonEncode({
          'active': 'remote',
          'profiles': [
            {
              'id': 'home',
              'name': 'Home',
              'order': [
                'private:lan',
                'private:tailscale',
                'private:wireguard',
                'direct',
                'route',
              ],
            },
            {
              'id': 'remote',
              'name': 'Remote',
              'order': [
                'private:tailscale',
                'private:wireguard',
                'private:pangolin',
                'private:twingate',
              ],
            },
          ],
        }),
      ),
    );
    expect(old.active.order, contains(const TraefikVia(NetworkKind.tailscale)));
    expect(
      old.profiles.first.order,
      contains(const TraefikVia(NetworkKind.lan)),
    );
    // A customized profile is left alone.
    final custom = ProfilePrefs.fromJson({
      'active': 'remote',
      'profiles': [
        {
          'id': 'remote',
          'name': 'Remote',
          'order': ['private:tailscale'],
        },
      ],
    });
    expect(custom.active.order, const [
      PrivateConnection(NetworkKind.tailscale),
    ]);
  });

  test('settings validate and round trip Traefik addresses', () {
    expect(isValidHostPort('100.64.0.5'), isTrue);
    expect(isValidHostPort('nexus.tailnet.ts.net:443'), isTrue);
    expect(isValidHostPort('https://x'), isFalse);
    expect(isValidHostPort('host/path'), isFalse);
    expect(isValidHostPort(''), isFalse);
    final back = UrlSettings.fromJson(
      jsonDecode(jsonEncode(settings.toJson())),
    );
    expect(back.traefikAddresses, {'tailscale': '100.64.0.5'});
    expect(
      UrlSettings.fromJson({
        'traefikAddresses': {'lan': 'bad/value'},
      }).traefikAddresses,
      isEmpty,
    );
  });
}
