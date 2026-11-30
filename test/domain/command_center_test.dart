import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/command_center.dart';
import 'package:nexus_pulse/domain/freshness.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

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
    '"Check Nexus storage" says metrics are unavailable and shows no numbers',
    () {
      final r = searchCommands('Check Nexus storage', ctx());
      final info = r.whereType<InfoResult>().first;
      expect(info.title, contains('not available'));
      expect(
        RegExp(r'\d+\s*%|\d+\s*(GB|TB|MB)')
            .hasMatch('${info.title} ${info.subtitle}'),
        isFalse,
      );
    },
  );

  test('"Show stopped containers" says container status is not available', () {
    final r = searchCommands('Show stopped containers', ctx());
    expect(r.first, isA<InfoResult>());
    expect(r.first.title, contains('Container status'));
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
