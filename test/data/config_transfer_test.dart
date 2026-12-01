import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_transfer.dart';
import 'package:nexus_pulse/domain/dashboard.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

ServiceInstance inst(String id, {String? slug, String? override}) =>
    ServiceInstance(
      id: id,
      integrationSlug: slug ?? id,
      displayName: id,
      slug: slug ?? id,
      urlOverride: override,
    );

void main() {
  test('export is a versioned document without secrets', () {
    final json = exportConfig(
      AppConfig(
        url: const UrlSettings(baseDomain: 'example.com'),
        instances: [inst('radarr')],
      ),
      now: DateTime.utc(2026),
    );
    final doc = jsonDecode(json) as Map<String, Object?>;
    expect(doc['format'], exportFormat);
    expect(doc['version'], exportVersion);
    expect(
      json,
      isNot(matches(RegExp('apiKey|password|token', caseSensitive: false))),
    );
  });

  test('export then import into an empty app restores everything', () {
    final original = AppConfig(
      url: const UrlSettings(
        baseDomain: 'example.com',
        subdomainOverrides: {'immich': 'photos'},
      ),
      instances: [
        inst('radarr'),
        inst('qui', override: 'https://qui.example.org'),
      ],
    );
    final result = importConfig(exportConfig(original), AppConfig());
    expect(result.added.map((i) => i.id), ['radarr', 'qui']);
    expect(result.config.url.baseDomain, 'example.com');
    expect(result.config.url.subdomainOverrides, {'immich': 'photos'});
    expect(result.config.instances.last.urlOverride, 'https://qui.example.org');
  });

  test('import skips duplicates and never overwrites existing services', () {
    final current = AppConfig(
      url: const UrlSettings(baseDomain: 'example.com'),
      instances: [inst('qui', override: 'https://mine.example.org')],
    );
    final incoming = exportConfig(
      AppConfig(
        url: const UrlSettings(baseDomain: 'other.example.net'),
        instances: [
          inst('qui', override: 'https://mine.example.org/'),
          inst('radarr'),
        ],
      ),
    );
    final result = importConfig(incoming, current);
    expect(result.skipped.single.instance.id, 'qui');
    expect(result.added.single.id, 'radarr');
    expect(
      result.config.instances.first.urlOverride,
      'https://mine.example.org',
    );
    // Existing base domain is kept.
    expect(result.config.url.baseDomain, 'example.com');
    expect(result.settingsFilled, isEmpty);
  });

  test('import keeps the current dashboard layouts and hosts', () {
    final current = AppConfig(
      dashboard: DashboardPrefs.initial().duplicateActive('Travel'),
      hosts: const [
        MonitoredHost(
          id: 'nexus',
          name: 'Nexus',
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:9465',
        ),
      ],
    );
    final result = importConfig(
      exportConfig(AppConfig(instances: [inst('radarr')])),
      current,
    );
    expect(result.config.dashboard.active.name, 'Travel');
    expect(result.config.hosts.single.id, 'nexus');
  });

  test('an id collision with a different service gets a new id', () {
    final current = AppConfig(
      instances: [inst('radarr', override: 'https://a.example.org')],
    );
    final incoming = exportConfig(
      AppConfig(instances: [inst('radarr', override: 'https://b.example.org')]),
    );
    final result = importConfig(incoming, current);
    expect(result.added.single.id, 'radarr-2');
    expect(result.added.single.urlOverride, 'https://b.example.org');
  });

  test('existing subdomain overrides win; new ones are added', () {
    final current = AppConfig(
      url: UrlSettings(subdomainOverrides: {'immich': 'pics'}),
    );
    final incoming = exportConfig(
      AppConfig(
        url: UrlSettings(
          baseDomain: 'example.com',
          subdomainOverrides: {'immich': 'photos', 'authentik': 'auth'},
        ),
      ),
    );
    final result = importConfig(incoming, current);
    expect(result.config.url.subdomainOverrides, {
      'immich': 'pics',
      'authentik': 'auth',
    });
    expect(result.config.url.baseDomain, 'example.com');
    expect(result.settingsFilled, ['base domain', '1 subdomain overrides']);
  });

  for (final (name, source) in [
    ('not JSON', '{'),
    (
      'a profile instead of an export',
      jsonEncode({'format': 'nexus-pulse-profile', 'version': 1}),
    ),
    (
      'a newer export',
      jsonEncode({
        'format': exportFormat,
        'version': 99,
        'config': <String, Object>{},
      }),
    ),
    (
      'a newer config schema',
      jsonEncode({
        'format': exportFormat,
        'version': 1,
        'config': {'schemaVersion': 99},
      }),
    ),
  ]) {
    test('rejects $name', () {
      expect(
        () => importConfig(source, AppConfig()),
        throwsA(isA<ConfigImportError>()),
      );
    });
  }
}
