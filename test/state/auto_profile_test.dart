import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/net/home_probe.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/auto_profile.dart';
import 'package:nexus_pulse/domain/profile.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';
import 'package:nexus_pulse/state/auto_profile.dart';
import 'package:nexus_pulse/state/providers.dart';
import 'package:nexus_pulse/state/timeline.dart';

void main() {
  group('autoProfileTarget', () {
    const prefs = AutoProfilePrefs(enabled: true);
    const ids = ['home', 'remote'];

    test('home when Traefik answers, away when not', () {
      expect(
        autoProfileTarget(
          prefs: prefs,
          atHome: true,
          activeId: 'remote',
          profileIds: ids,
        ),
        'home',
      );
      expect(
        autoProfileTarget(
          prefs: prefs,
          atHome: false,
          activeId: 'home',
          profileIds: ids,
        ),
        'remote',
      );
    });

    test('no change when off, already active, untestable or missing', () {
      expect(
        autoProfileTarget(
          prefs: const AutoProfilePrefs(),
          atHome: true,
          activeId: 'remote',
          profileIds: ids,
        ),
        isNull,
      );
      expect(
        autoProfileTarget(
          prefs: prefs,
          atHome: true,
          activeId: 'home',
          profileIds: ids,
        ),
        isNull,
      );
      expect(
        autoProfileTarget(
          prefs: prefs,
          atHome: null,
          activeId: 'home',
          profileIds: ids,
        ),
        isNull,
      );
      expect(
        autoProfileTarget(
          prefs: prefs.copyWith(awayProfileId: 'gone'),
          atHome: false,
          activeId: 'home',
          profileIds: ids,
        ),
        isNull,
      );
    });
  });

  group('controller', () {
    late InMemoryStore store;
    late List<(String, int, String?)> probes;
    late bool answers;

    ProviderContainer make() {
      final c = ProviderContainer(
        overrides: [
          configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
          homeProbeProvider.overrideWithValue((
            address, {
            required defaultPort,
            tlsHost,
          }) async {
            probes.add((address, defaultPort, tlsHost));
            return answers;
          }),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<void> seed({bool enabled = true, String active = 'remote'}) =>
        ConfigRepository(store).save(
          AppConfig(
            url: const UrlSettings(
              baseDomain: 'example.com',
              traefikAddresses: {'lan': '192.168.1.10'},
            ),
            instances: const [
              ServiceInstance(
                id: 'grafana',
                integrationSlug: 'grafana',
                displayName: 'Grafana',
                slug: 'grafana',
              ),
            ],
            profiles: ProfilePrefs.initial().select(active),
            autoProfile: AutoProfilePrefs(enabled: enabled),
          ),
        );

    setUp(() {
      store = InMemoryStore();
      probes = [];
      answers = true;
    });

    test('switches to home and checks the certificate of a service', () async {
      await seed();
      final c = make();
      await c.read(autoProfileProvider.notifier).evaluate();
      final config = await c.read(configProvider.future);
      expect(config.profiles.activeId, 'home');
      expect(config.autoProfile.enabled, isTrue);
      expect(probes.single, ('192.168.1.10', 443, 'grafana.example.com'));
      expect(c.read(autoProfileProvider)!.atHome, isTrue);
      final events = c.read(timelineProvider);
      expect(events.single.detail, 'Automatic');
    });

    test('switches away when Traefik does not answer', () async {
      await seed(active: 'home');
      answers = false;
      final c = make();
      await c.read(autoProfileProvider.notifier).evaluate();
      expect((await c.read(configProvider.future)).profiles.activeId, 'remote');
    });

    test('does nothing when turned off', () async {
      await seed(enabled: false);
      final c = make();
      await c.read(autoProfileProvider.notifier).evaluate();
      expect(probes, isEmpty);
      expect((await c.read(configProvider.future)).profiles.activeId, 'remote');
    });

    test('a manual choice turns automatic switching off', () async {
      await seed();
      final c = make();
      await c.read(configProvider.notifier).setActiveProfile('home');
      expect(
        (await c.read(configProvider.future)).autoProfile.enabled,
        isFalse,
      );
    });
  });

  group('traefikAnswers', () {
    test('true when something listens, false when nothing does', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) => s.destroy());
      addTearDown(server.close);
      expect(
        await traefikAnswers('127.0.0.1:${server.port}', defaultPort: 443),
        isTrue,
      );
      final closedPort = server.port;
      await server.close();
      expect(
        await traefikAnswers('127.0.0.1:$closedPort', defaultPort: 443),
        isFalse,
      );
    });

    test('false when the certificate cannot be verified', () async {
      // A plain TCP server cannot complete a TLS handshake.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) => s.destroy());
      addTearDown(server.close);
      expect(
        await traefikAnswers(
          '127.0.0.1:${server.port}',
          defaultPort: 443,
          tlsHost: 'grafana.example.com',
        ),
        isFalse,
      );
    });
  });
}
