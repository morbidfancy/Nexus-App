import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/monitoring/pairing_client.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

const hostId = '0123456789abcdef0123456789abcdef';
final now = DateTime.utc(2026, 12, 1, 10);
final link = PairingLink(
  agentUrl: Uri.parse('http://100.64.0.5:9465'),
  code: 'abcdefghijklmnopqrstuv',
  hostId: hostId,
  hostName: 'Nexus',
  expiresAt: now.add(const Duration(minutes: 10)),
);

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  test('pairs when the agent identity matches', () async {
    final posts = <http.Request>[];
    final client = MockClient((r) async {
      if (r.url.path == '/v1/health') {
        return json({'status': 'ok', 'hostId': hostId});
      }
      posts.add(r);
      return json({
        'deviceId': 'd1',
        'token': 't' * 43,
        'scopes': ['metrics', 'containers'],
        'hostId': hostId,
      });
    });
    final outcome = await redeemPairing(client, link, now: now);
    expect(outcome, isA<Paired>());
    expect((outcome as Paired).result.scopes, {
      Scope.metrics,
      Scope.containers,
    });
    expect(posts.single.method, 'POST');
    expect(posts.single.url.path, '/v1/pair');
    expect(jsonDecode(posts.single.body), {'code': link.code});
  });

  test('a different host at the address never receives the code', () async {
    var posted = false;
    final client = MockClient((r) async {
      if (r.method == 'POST') posted = true;
      return json({'status': 'ok', 'hostId': 'f' * 32});
    });
    final outcome = await redeemPairing(client, link, now: now);
    expect(outcome, isA<PairingFailed>());
    expect(posted, isFalse);
  });

  test('an expired link makes no request', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return json({});
    });
    final outcome = await redeemPairing(
      client,
      link,
      now: now.add(const Duration(minutes: 11)),
    );
    expect((outcome as PairingFailed).message, contains('expired'));
    expect(calls, 0);
  });

  test('rejected codes and identity changes in the answer fail', () async {
    final rejected = await redeemPairing(
      MockClient(
        (r) async => r.url.path == '/v1/health'
            ? json({'hostId': hostId})
            : json({}, 403),
      ),
      link,
      now: now,
    );
    expect((rejected as PairingFailed).message, contains('invalid'));
    final swapped = await redeemPairing(
      MockClient(
        (r) async => r.url.path == '/v1/health'
            ? json({'hostId': hostId})
            : json({
                'deviceId': 'd',
                'token': 't' * 43,
                'scopes': ['metrics'],
                'hostId': 'e' * 32,
              }),
      ),
      link,
      now: now,
    );
    expect(swapped, isA<PairingFailed>());
  });

  test('self-revoke sends only the allowlisted POST with the token', () async {
    late http.Request seen;
    final ok = await revokeSelf(
      MockClient((r) async {
        seen = r;
        return http.Response('', 204);
      }),
      Uri.parse('http://100.64.0.5:9465'),
      'tok' * 15,
    );
    expect(ok, isTrue);
    expect(seen.url.path, '/v1/devices/self/revoke');
    expect(seen.headers['Authorization'], 'Bearer ${'tok' * 15}');
    expect(
      await revokeSelf(
        MockClient((_) async => throw http.ClientException('x')),
        Uri.parse('http://h:1'),
        't',
      ),
      isFalse,
    );
  });
}
