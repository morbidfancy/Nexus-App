import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/data/profile_import.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

String profile(Map<String, Object?> url) =>
    jsonEncode({'format': profileFormat, 'version': 1, 'url': url});

void main() {
  test('imports base domain and subdomain overrides', () {
    final p = parseProfile(
      profile({
        'baseDomain': 'example.com',
        'subdomainOverrides': {'immich': 'photos', 'authentik': 'auth'},
      }),
    );
    final s = p.applyTo(const UrlSettings());
    expect(s.baseDomain, 'example.com');
    expect(s.protocol, 'https');
    expect(s.subdomainOverrides['immich'], 'photos');
  });

  test('importing a profile never overrides instance-level configuration', () {
    final s = parseProfile(
      profile({
        'baseDomain': 'example.com',
        'subdomainOverrides': {'qui': 'torrents'},
      }),
    ).applyTo(const UrlSettings(baseDomain: 'old.example.net'));

    const configured = ServiceInstance(
      id: 'qui',
      integrationSlug: 'qui',
      displayName: 'QUI',
      slug: 'qui',
      urlOverride: 'https://qui.mine.example.org',
    );
    final r = const UrlResolver().resolve(
      configured,
      s,
      const TraefikRoute(),
    ) as ResolvedUrl;
    expect(r.uri.toString(), 'https://qui.mine.example.org');

    const unconfigured = ServiceInstance(
      id: 'q2',
      integrationSlug: 'qui',
      displayName: 'QUI',
      slug: 'qui',
    );
    final g = const UrlResolver().resolve(
      unconfigured,
      s,
      const TraefikRoute(),
    ) as ResolvedUrl;
    expect(g.uri.host, 'torrents.example.com');
  });

  for (final (name, source) in [
    ('not JSON', '{'),
    (
      'wrong format',
      jsonEncode({'format': 'x', 'version': 1, 'url': <String, Object>{}}),
    ),
    (
      'newer version',
      jsonEncode({
        'format': profileFormat,
        'version': 99,
        'url': <String, Object>{},
      }),
    ),
    ('bad domain', profile({'baseDomain': 'not_a_domain'})),
    ('bad protocol', profile({'protocol': 'ftp'})),
    ('bad path', profile({'defaultPath': 'web'})),
    (
      'bad subdomain',
      profile({
        'subdomainOverrides': {'immich': 'Photos!'},
      }),
    ),
    (
      'bad slug',
      profile({
        'subdomainOverrides': {'Immich App': 'photos'},
      }),
    ),
  ]) {
    test('rejects $name', () {
      expect(() => parseProfile(source), throwsA(isA<ProfileImportError>()));
    });
  }
}
