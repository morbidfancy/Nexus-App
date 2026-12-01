import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/integrations/adapter.dart';
import 'package:nexus_pulse/integrations/adapters.dart';

final base = Uri.parse('http://100.64.0.5:7878');

IntegrationRequest req(
  Future<http.Response> Function(http.Request r) handler, {
  Map<String, String> secrets = const {},
  List<AllowedWrite> allowed = const [],
}) => IntegrationRequest(
  client: ReadOnlyClient(MockClient(handler), allowedWrites: allowed),
  base: base,
  secrets: secrets,
);

http.Response j(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  group('arr', () {
    Future<http.Response> radarr(http.Request r) async {
      expect(r.method, 'GET');
      expect(r.headers['X-Api-Key'], 'k');
      return switch (r.url.path) {
        '/api/v3/system/status' => j({'version': '5.2.0'}),
        '/api/v3/health' => j([
          {
            'source': 'IndexerStatusCheck',
            'type': 'warning',
            'message': 'Indexers unavailable',
          },
        ]),
        '/api/v3/queue/status' => j({
          'totalCount': 3,
          'errors': false,
          'warnings': false,
        }),
        _ => http.Response('', 404),
      };
    }

    test('reports version, health issues and queue', () async {
      final r = await runAdapter(
        const ArrAdapter(apiVersion: 'v3'),
        req(radarr, secrets: {'apiKey': 'k'}),
      );
      final ok = r as ReportOk;
      expect(ok.version, '5.2.0');
      expect(ok.warnings, 1);
      expect(ok.items.last.value, '3 items');
    });

    test('requires the API key before sending anything', () async {
      var called = false;
      final r = await runAdapter(
        const ArrAdapter(apiVersion: 'v3'),
        req((_) async {
          called = true;
          return j({});
        }),
      );
      expect((r as ReportError).kind, ReportErrorKind.missingCredentials);
      expect(called, isFalse);
    });

    test('401 means credentials rejected', () async {
      final r = await runAdapter(
        const ArrAdapter(apiVersion: 'v3'),
        req((_) async => http.Response('', 401), secrets: {'apiKey': 'bad'}),
      );
      expect((r as ReportError).kind, ReportErrorKind.unauthorized);
    });

    test(
      'redirect to Authentik means sign-in required; nothing follows it',
      () async {
        var calls = 0;
        final r = await runAdapter(
          const ArrAdapter(apiVersion: 'v3'),
          req((_) async {
            calls++;
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://auth.example.com/application/o/authorize/',
              },
            );
          }, secrets: {'apiKey': 'k'}),
        );
        expect((r as ReportError).kind, ReportErrorKind.signInRequired);
        expect(calls, 1);
      },
    );

    test('Prowlarr reports indexers', () async {
      final r = await runAdapter(
        const ArrAdapter(apiVersion: 'v1', indexers: true),
        req(
          (r) async => switch (r.url.path) {
            '/api/v1/system/status' => j({'version': '1.20'}),
            '/api/v1/health' => j(<Object>[]),
            '/api/v1/indexer' => j(<Object>[
              <String, Object>{},
              <String, Object>{},
              <String, Object>{},
            ]),
            '/api/v1/indexerstatus' => j(<Object>[<String, Object>{}]),
            _ => http.Response('', 404),
          },
          secrets: {'apiKey': 'k'},
        ),
      ) as ReportOk;
      expect(r.items.last.value, '3 configured · 1 disabled after failures');
      expect(r.warnings, 1);
    });
  });

  test('Seerr works without a key and adds counts with one', () async {
    Future<http.Response> h(http.Request r) async => switch (r.url.path) {
      '/api/v1/status' => j({'version': '2.0', 'updateAvailable': false}),
      '/api/v1/request/count' =>
        r.headers['X-Api-Key'] == 'k'
            ? j({'pending': 2, 'processing': 1, 'available': 9})
            : http.Response('', 403),
      _ => http.Response('', 404),
    };
    final anon = await runAdapter(const SeerrAdapter(), req(h)) as ReportOk;
    expect(anon.items.last.value, contains('Add an API key'));
    final keyed = await runAdapter(
      const SeerrAdapter(),
      req(h, secrets: {'apiKey': 'k'}),
    ) as ReportOk;
    expect(keyed.items.last.value, '2 pending · 1 processing · 9 available');
  });

  test('Authentik reports not ready on 503', () async {
    final r = await runAdapter(
      const AuthentikAdapter(),
      req(
        (r) async => r.url.path == '/-/health/ready/'
            ? http.Response('', 503)
            : http.Response('', 204),
      ),
    ) as ReportOk;
    expect(r.errors, 1);
  });

  test('Traefik summarizes router errors', () async {
    final r = await runAdapter(
      const TraefikAdapter(),
      req(
        (r) async => switch (r.url.path) {
          '/api/version' => j({'Version': '3.1'}),
          '/api/overview' => j({
            'http': {
              'routers': {'total': 20, 'warnings': 0, 'errors': 1},
              'services': {'total': 18, 'warnings': 1, 'errors': 0},
              'middlewares': {'total': 5, 'warnings': 0, 'errors': 0},
            },
          }),
          _ => http.Response('', 404),
        },
      ),
    ) as ReportOk;
    expect(r.version, '3.1');
    expect(r.errors, 1);
    expect(r.warnings, 1);
  });

  group('Beszel', () {
    Future<http.Response> hub(http.Request r) async {
      if (r.url.path == '/api/collections/users/auth-with-password') {
        expect(r.method, 'POST');
        final body = jsonDecode(r.body) as Map;
        return body['password'] == 'pw'
            ? j({'token': 'T'})
            : http.Response('', 400);
      }
      expect(r.method, 'GET');
      expect(r.headers['Authorization'], 'T');
      return j({
        'items': [
          {'name': 'nexus', 'status': 'up'},
          {'name': 'pi', 'status': 'down'},
        ],
      });
    }

    test('signs in through the allowlisted login only', () async {
      final r = await runAdapter(
        const BeszelAdapter(),
        req(
          hub,
          secrets: {'email': 'a@example.com', 'password': 'pw'},
          allowed: const BeszelAdapter().allowedWrites,
        ),
      ) as ReportOk;
      expect(r.items.first.value, '2 monitored · 1 up');
      expect(r.items.last.label, 'pi');
    });

    test(
      'without the allowlist the login is blocked by the read-only client',
      () async {
        final r = await runAdapter(
          const BeszelAdapter(),
          req(hub, secrets: {'email': 'a@example.com', 'password': 'pw'}),
        );
        expect((r as ReportError).kind, ReportErrorKind.blocked);
      },
    );
  });

  test('malformed answers never become data', () async {
    final r = await runAdapter(
      const JellyfinAdapter(),
      req((_) async => http.Response('<html>', 200)),
    );
    expect((r as ReportError).kind, ReportErrorKind.unexpected);
    final shape = await runAdapter(
      const JellyfinAdapter(),
      req((_) async => j([1, 2])),
    );
    expect((shape as ReportError).kind, ReportErrorKind.unexpected);
  });

  test('adapters exist only for integrations with known APIs', () {
    expect(adapterFor('dockhand'), isNull);
    expect(adapterFor('qui'), isNull);
    expect(adapterFor('radarr'), isNotNull);
  });

  test('every adapter belongs to a built-in API-level integration', () {
    final registry = IntegrationRegistry(builtinIntegrations);
    for (final slug in adapterSlugs) {
      expect(registry.lookup(slug)?.type, IntegrationType.api, reason: slug);
    }
  });
}
