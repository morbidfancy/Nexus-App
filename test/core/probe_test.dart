import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/core/health/probe.dart';

final base = Uri.parse('https://radarr.example.com');
const api = ProbeSpec(
  path: '/api/v3/system/status',
  expectJson: true,
  versionField: 'version',
);

http.Response json(String body, [int status = 200]) =>
    http.Response(body, status, headers: {'content-type': 'application/json'});

void main() {
  test('verified with version on expected JSON', () async {
    final c = MockClient((r) async {
      expect(
        r.url.toString(),
        'https://radarr.example.com/api/v3/system/status',
      );
      return json('{"version":"5.2.0"}');
    });
    final r = await probe(c, base, api);
    expect(r, isA<Verified>().having((v) => v.version, 'version', '5.2.0'));
  });

  test('keeps a base path from a reverse proxy', () async {
    final c = MockClient((r) async {
      expect(r.url.path, '/radarr/api/v3/system/status');
      return json('{}');
    });
    expect(
      await probe(c, Uri.parse('https://h.example.com/radarr/'), api),
      isA<Verified>(),
    );
  });

  test('reports an Authentik forward-auth redirect as needs sign-in', () async {
    final c = MockClient(
      (r) async => http.Response(
        '',
        302,
        headers: {
          'location':
              'https://auth.example.com/application/o/authorize/?client_id=x',
        },
      ),
    );
    expect(await probe(c, base, api), isA<NeedsSignIn>());
  });

  test('reports an Authentik HTML login page as needs sign-in', () async {
    final c = MockClient(
      (r) async => http.Response(
        '<html><title>authentik</title></html>',
        200,
        headers: {'content-type': 'text/html'},
      ),
    );
    expect(await probe(c, base, api), isA<NeedsSignIn>());
  });

  test('a normal page that mentions Authentik is not a login page', () async {
    final c = MockClient(
      (r) async => http.Response(
        '<html><title>Homarr</title><a>Open authentik</a></html>',
        200,
        headers: {'content-type': 'text/html'},
      ),
    );
    expect(await probe(c, base, const ProbeSpec()), isA<Reachable>());
  });

  test('follows ordinary redirects', () async {
    var calls = 0;
    final c = MockClient((r) async {
      calls++;
      return r.url.path == '/api/v3/system/status'
          ? http.Response(
              '',
              301,
              headers: {'location': '/v2/api/v3/system/status'},
            )
          : json('{"version":"1"}');
    });
    expect(await probe(c, base, api), isA<Verified>());
    expect(calls, 2);
  });

  test('stops after too many redirects', () async {
    final c = MockClient(
      (r) async => http.Response('', 302, headers: {'location': '/loop'}),
    );
    expect(await probe(c, base, api), isA<Unavailable>());
  });

  test('401 means reachable but not verified', () async {
    final c = MockClient((_) async => http.Response('', 401));
    final r = await probe(c, base, api);
    expect(r, isA<Reachable>());
  });

  test('5xx means unavailable', () async {
    final c = MockClient((_) async => http.Response('', 502));
    expect(await probe(c, base, api), isA<Unavailable>());
  });

  test('non-JSON body is reachable, not verified', () async {
    final c = MockClient((_) async => http.Response('hello', 200));
    expect(await probe(c, base, api), isA<Reachable>());
  });

  test('reachability-only spec never claims verified', () async {
    final c = MockClient((_) async => json('{"version":"1"}'));
    expect(await probe(c, base, const ProbeSpec()), isA<Reachable>());
  });

  test('connection errors become values, never exceptions', () async {
    final c = MockClient((_) async => throw const SocketException('refused'));
    expect(await probe(c, base, api), isA<Unavailable>());
  });

  test('TLS failures are explained', () async {
    final c = MockClient(
      (_) async => throw const HandshakeException('bad cert'),
    );
    final r = await probe(c, base, api);
    expect(
      r,
      isA<Unavailable>().having((u) => u.reason, 'reason', contains('TLS')),
    );
  });

  test('timeouts are reported', () async {
    final c = MockClient((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return json('{}');
    });
    final r = await probe(
      c,
      base,
      api,
      timeout: const Duration(milliseconds: 20),
    );
    expect(
      r,
      isA<Unavailable>().having((u) => u.reason, 'reason', 'Timed out'),
    );
  });
}
