import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/freshness.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';
import 'package:nexus_pulse/domain/url_settings.dart';
import 'package:nexus_pulse/integrations/adapter.dart';
import 'package:nexus_pulse/integrations/adapters.dart';
import 'package:nexus_pulse/integrations/runner.dart';

final registry = IntegrationRegistry(builtinIntegrations);
const settings = UrlSettings(baseDomain: 'example.com');
final t = DateTime.utc(2026, 12, 1);

ServiceInstance radarr({
  List<PrivateEndpoint> endpoints = const [],
  String? override,
}) => ServiceInstance(
  id: 'radarr',
  integrationSlug: 'radarr',
  displayName: 'Radarr',
  slug: 'radarr',
  privateEndpoints: endpoints,
  urlOverride: override,
);

http.Response arr(http.Request r) => switch (r.url.path) {
  '/api/v3/system/status' => http.Response('{"version":"5"}', 200),
  '/api/v3/health' => http.Response('[]', 200),
  '/api/v3/queue/status' => http.Response('{"totalCount":0}', 200),
  _ => http.Response('', 404),
};

Future<IntegrationRun> run(
  ServiceInstance i,
  http.Client client, {
  Map<Uri, CheckRecord> checks = const {},
}) => runIntegration(
  adapter: adapterFor('radarr')!,
  instance: i,
  settings: settings,
  secrets: {'apiKey': 'SECRET'},
  checks: checks,
  rawClient: client,
  clock: () => t,
  integration: registry.lookup('radarr'),
);

void main() {
  test('private endpoints only; no fallback to the Traefik route', () async {
    final hosts = <String>[];
    final client = MockClient((r) async {
      hosts.add(r.url.host);
      throw http.ClientException('down');
    });
    final i = radarr(
      endpoints: const [
        PrivateEndpoint(kind: NetworkKind.lan, url: 'http://192.168.1.5:7878'),
        PrivateEndpoint(
          kind: NetworkKind.tailscale,
          url: 'http://100.64.0.5:7878',
        ),
      ],
    );
    final result = await run(i, client);
    expect((result.report as ReportError).kind, ReportErrorKind.unreachable);
    // Tailscale is tried before LAN, and the public route never.
    expect(hosts.toSet(), {'100.64.0.5', '192.168.1.5'});
    expect(hosts.first, '100.64.0.5');
  });

  test('credentials are not sent to an unconfirmed generated URL', () async {
    final sawKey = <bool>[];
    final client = MockClient((r) async {
      sawKey.add(r.headers.containsKey('X-Api-Key'));
      throw http.ClientException('no route');
    });
    final result = await run(radarr(), client);
    expect((result.report as ReportError).kind, ReportErrorKind.blocked);
    expect(sawKey, isNotEmpty);
    expect(
      sawKey.any((k) => k),
      isFalse,
      reason: 'only the unauthenticated probe ran',
    );
  });

  test(
    'a generated URL that passed an unauthenticated check gets the request',
    () async {
      final client = MockClient((r) async => arr(r));
      final result = await run(
        radarr(),
        client,
        checks: {
          Uri.parse('https://radarr.example.com/'): CheckRecord(
            const Reachable(latency: Duration.zero, detail: 'x'),
            t,
          ),
        },
      );
      expect(result.report, isA<ReportOk>());
      expect(result.endpoint.toString(), 'https://radarr.example.com/');
    },
  );

  test('a configured override is used directly', () async {
    final client = MockClient((r) async {
      expect(r.url.host, 'movies.example.org');
      return arr(r);
    });
    final result = await run(
      radarr(override: 'https://movies.example.org'),
      client,
    );
    expect(result.report, isA<ReportOk>());
  });

  test('a generated URL behind SSO reports sign-in required without sending the key', () async {
    final client = MockClient((r) async {
      expect(r.headers.containsKey('X-Api-Key'), isFalse);
      return http.Response(
        '',
        302,
        headers: {'location': 'https://auth.example.com/if/flow/login/'},
      );
    });
    final result = await run(radarr(), client);
    expect((result.report as ReportError).kind, ReportErrorKind.signInRequired);
  });

  test(
    'Traefik over Tailscale uses a connection to the configured address',
    () async {
      final connected = <String>[];
      final result = await runIntegration(
        adapter: adapterFor('radarr')!,
        instance: radarr(),
        settings: const UrlSettings(
          baseDomain: 'example.com',
          traefikAddresses: {'tailscale': '100.64.0.5'},
        ),
        secrets: {'apiKey': 'SECRET'},
        checks: const {},
        rawClient: MockClient(
          (_) async => throw StateError('raw client must not be used'),
        ),
        clock: () => t,
        integration: registry.lookup('radarr'),
        order: const [TraefikVia(NetworkKind.tailscale)],
        viaClient: (connectTo) {
          connected.add(connectTo);
          return MockClient((r) async {
            expect(
              r.url.host,
              'radarr.example.com',
              reason: 'URL host kept for TLS and Host',
            );
            return arr(r);
          });
        },
      );
      expect(result.report, isA<ReportOk>());
      expect(connected, isNotEmpty);
      expect(connected.toSet(), {'100.64.0.5'});
    },
  );
}
