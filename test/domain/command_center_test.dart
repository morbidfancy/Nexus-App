import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/command_center.dart';
import 'package:nexus_pulse/domain/freshness.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

import '../support/fixtures.dart';

final registry = IntegrationRegistry(builtinIntegrations);
final now = DateTime.utc(2026, 11, 30, 12);

ServiceInstance inst(String slug, {bool favorite = false}) => ServiceInstance(
  id: slug,
  integrationSlug: slug,
  displayName: registry.lookup(slug)!.name,
  slug: slug,
  favorite: favorite,
);

CommandContext ctx({
  List<ServiceInstance>? instances,
  Map<Uri, CheckRecord> checks = const {},
}) => CommandContext(
  instances:
      instances ??
      [inst('jellyfin', favorite: true), inst('immich'), inst('radarr')],
  integrations: registry.all,
  settings: const UrlSettings(baseDomain: 'example.com'),
  checks: checks,
  now: now,
);

void main() {
  test('empty query suggests favorites to open, then screens', () {
    final r = searchCommands('', ctx());
    expect(r.first, isA<OpenServiceResult>());
    expect(r.first.title, 'Open Jellyfin');
    expect(
      r.whereType<NavigateResult>().map((n) => n.route),
      contains('/settings'),
    );
  });

  test('"Open Jellyfin" puts the launch first', () {
    final r = searchCommands('Open Jellyfin', ctx());
    expect(r.first, isA<OpenServiceResult>());
    expect(
      (r.first as OpenServiceResult).uri.toString(),
      'https://jellyfin.example.com/',
    );
  });

  test('"Find Immich" shows the service first', () {
    final r = searchCommands('Find Immich', ctx());
    expect(r.first, isA<ShowServiceResult>());
    expect((r.first as ShowServiceResult).instance.id, 'immich');
  });

  test('services not added yet are offered from the catalog', () {
    final r = searchCommands('sonarr', ctx());
    expect(r.whereType<AddServiceResult>().single.integration.slug, 'sonarr');
  });

  test(
    '"Check Nexus storage" without an agent says so and links to settings',
    () {
      final r = searchCommands('Check Nexus storage', ctx());
      expect(r.first.title, 'No monitoring agent configured');
      expect(r.whereType<NavigateResult>().first.route, '/settings');
      final text = r.map((x) => '${x.title} ${x.subtitle}').join(' ');
      expect(RegExp(r'\d+\s*%|\d+\s*(GB|TB|MB)').hasMatch(text), isFalse);
    },
  );

  test('"Check Nexus storage" with an agent reports measured usage', () {
    final c = CommandContext(
      instances: const [],
      integrations: registry.all,
      settings: const UrlSettings(),
      checks: const {},
      now: now,
      hosts: [
        HostView(
          id: 'nexus',
          name: 'Nexus',
          snapshot: sampleSnapshot(),
          freshness: DataFreshness.live,
        ),
      ],
    );
    final r = searchCommands('Check Nexus storage', c);
    expect(r.first.title, 'Nexus');
    expect(r.first.subtitle, '/ 25% used, 750 GB free');
    expect(r.whereType<NavigateResult>().first.route, '/host/nexus');
  });

  test('a host without a reading never gets invented numbers', () {
    final c = CommandContext(
      instances: const [],
      integrations: registry.all,
      settings: const UrlSettings(),
      checks: const {},
      now: now,
      hosts: const [
        HostView(
          id: 'nexus',
          name: 'Nexus',
          snapshot: null,
          freshness: DataFreshness.disconnected,
        ),
      ],
    );
    expect(searchCommands('cpu', c).first.title, 'Nexus: no reading yet');
  });

  test('"Show stopped containers" without an agent says so', () {
    final r = searchCommands('Show stopped containers', ctx());
    expect(r.first.title, 'No monitoring agent configured');
  });

  test('"Show stopped containers" lists them from the agent', () {
    ContainerInfo c(String name, String state, String status) => ContainerInfo(
      name: name,
      image: 'i',
      state: state,
      status: status,
      health: const Unsupported('none'),
      composeProject: null,
      cpuPercent: const Unsupported('x'),
      memoryBytes: const Unsupported('x'),
      memoryLimitBytes: const Unsupported('x'),
      restartCount: const Unsupported('x'),
    );
    final snap = HostSnapshot.fromJson({
      ...sampleSnapshot().toJson(),
      'containers': {
        'state': 'ok',
        'value': [
          c('jellyfin', 'running', 'Up 2 hours').toJson(),
          c('backup-job', 'exited', 'Exited (0) 3 hours ago').toJson(),
        ],
      },
    });
    final r = searchCommands(
      'Show stopped containers',
      CommandContext(
        instances: const [],
        integrations: registry.all,
        settings: const UrlSettings(),
        checks: const {},
        now: now,
        hosts: [
          HostView(
            id: 'nexus',
            name: 'Nexus',
            snapshot: snap,
            freshness: DataFreshness.live,
          ),
        ],
      ),
    );
    expect(r.first.title, 'Nexus: 1 stopped container');
    expect(r.first.subtitle, 'backup-job (Exited (0) 3 hours ago)');
    expect(
      r.whereType<NavigateResult>().first.route,
      '/host/nexus/containers?filter=stopped',
    );
  });

  test('"Show unhealthy services" lists only unavailable ones', () {
    final checks = {
      Uri.parse('https://jellyfin.example.com/'): CheckRecord(
        const Unavailable('Timed out'),
        now,
      ),
      Uri.parse('https://immich.example.com/'): CheckRecord(
        const Verified(latency: Duration.zero),
        now,
      ),
    };
    final r = searchCommands('Show unhealthy services', ctx(checks: checks));
    final shown = r.whereType<ShowServiceResult>().toList();
    expect(shown.map((s) => s.instance.id), ['jellyfin']);
    expect(shown.single.subtitle, contains('Timed out'));
  });

  test('unhealthy before any check explains why there is nothing', () {
    final r = searchCommands('unhealthy', ctx());
    expect(r.single.title, 'No services checked yet');
  });

  test('"Check network status" reports connectivity honestly', () {
    final checks = {
      Uri.parse('https://jellyfin.example.com/'): CheckRecord(
        const Unavailable('x'),
        now,
      ),
    };
    final r = searchCommands('Check network status', ctx(checks: checks));
    expect(r.first.title, 'Connectivity: Disconnected');
  });

  test('screens are reachable by name', () {
    expect(
      searchCommands('settings', ctx()).whereType<NavigateResult>().first.route,
      '/settings',
    );
    expect(
      searchCommands('catalog', ctx()).whereType<NavigateResult>().first.route,
      '/catalog',
    );
  });

  test('no match explains what to try', () {
    final r = searchCommands('zzzz', ctx());
    expect(r.single, isA<InfoResult>());
  });
}
