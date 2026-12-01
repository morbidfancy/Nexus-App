import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/monitoring/agent_client.dart';

import '../support/fixtures.dart';

final base = Uri.parse('http://100.64.0.5:9465');
final token = 't' * 40;

void main() {
  test('fetches and decodes a snapshot, sending the bearer token', () async {
    final c = MockClient((r) async {
      expect(r.method, 'GET');
      expect(r.url.toString(), 'http://100.64.0.5:9465/v1/snapshot');
      expect(r.headers['Authorization'], 'Bearer $token');
      return http.Response(jsonEncode(sampleSnapshot().toJson()), 200);
    });
    final r = await fetchSnapshot(c, base, token);
    expect(r, isA<AgentOk>());
    expect((r as AgentOk).snapshot.host.hostname.valueOrNull, 'nexus');
  });

  test('a redirect is not followed, so the token goes nowhere else', () async {
    final seen = <Uri>[];
    final c = MockClient((r) async {
      seen.add(r.url);
      return http.Response(
        '',
        302,
        headers: {'location': 'https://evil.example.com/'},
      );
    });
    final r = await fetchSnapshot(c, base, token);
    expect(r, isA<AgentError>());
    expect(seen.length, 1);
  });

  final cases = <(String, int, AgentErrorKind)>[
    ('401', 401, AgentErrorKind.unauthorized),
    ('429', 429, AgentErrorKind.unauthorized),
    ('503', 503, AgentErrorKind.notReady),
    ('500', 500, AgentErrorKind.badResponse),
  ];
  for (final (name, status, kind) in cases) {
    test('HTTP $name maps to ${kind.name}', () async {
      final r = await fetchSnapshot(
        MockClient((_) async => http.Response('', status)),
        base,
        token,
      );
      expect((r as AgentError).kind, kind);
    });
  }

  test('a non-agent body is a bad response, not data', () async {
    final r = await fetchSnapshot(
      MockClient((_) async => http.Response('<html>', 200)),
      base,
      token,
    );
    expect((r as AgentError).kind, AgentErrorKind.badResponse);
  });

  test('a newer snapshot schema asks to update the app', () async {
    final body = jsonEncode({...sampleSnapshot().toJson(), 'schema': 99});
    final r = await fetchSnapshot(
      MockClient((_) async => http.Response(body, 200)),
      base,
      token,
    );
    expect((r as AgentError).kind, AgentErrorKind.tooNew);
  });

  test('connection failures and timeouts are unreachable', () async {
    final down = await fetchSnapshot(
      MockClient((_) async => throw const SocketException('refused')),
      base,
      token,
    );
    expect((down as AgentError).kind, AgentErrorKind.unreachable);
    final slow = await fetchSnapshot(
      MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response('', 200);
      }),
      base,
      token,
      timeout: const Duration(milliseconds: 10),
    );
    expect((slow as AgentError).message, 'Timed out');
  });
}
