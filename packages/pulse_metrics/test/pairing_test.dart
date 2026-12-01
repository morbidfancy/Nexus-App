import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

final link = PairingLink(
  agentUrl: Uri.parse('http://100.64.0.5:9465'),
  code: 'abcdefghijklmnop0123',
  hostId: '0123456789abcdef0123456789abcdef',
  hostName: 'Nexus',
  expiresAt: DateTime.utc(2026, 12, 1, 12),
);

void main() {
  test('link round trip', () {
    final back = PairingLink.parse(link.toString());
    expect(back.agentUrl, link.agentUrl);
    expect(back.code, link.code);
    expect(back.hostId, link.hostId);
    expect(back.hostName, 'Nexus');
    expect(back.expiresAt, link.expiresAt);
    expect(link.toString(), startsWith('nexuspulse://pair?'));
  });

  test('expiry', () {
    expect(link.isExpired(DateTime.utc(2026, 12, 1, 11, 59)), isFalse);
    expect(link.isExpired(DateTime.utc(2026, 12, 1, 12)), isTrue);
  });

  for (final bad in [
    'https://evil.example.com/pair?c=x',
    'nexuspulse://pair?u=ftp://h&c=abcdefghijklmnop0123&h=0123456789abcdef0123456789abcdef&e=1',
    'nexuspulse://pair?u=http://h:1&c=short&h=0123456789abcdef0123456789abcdef&e=1',
    'nexuspulse://pair?u=http://h:1&c=abcdefghijklmnop0123&h=nothex&e=1',
    'nexuspulse://pair?u=http://h:1&c=abcdefghijklmnop0123&h=0123456789abcdef0123456789abcdef',
  ]) {
    test(
      'rejects $bad',
      () => expect(() => PairingLink.parse(bad), throwsFormatException),
    );
  }

  test('scopes and fingerprint', () {
    expect(Scope.parseList(['metrics', 'bogus', 'containers']), {
      Scope.metrics,
      Scope.containers,
    });
    expect(Scope.parseList('metrics, containers'), {
      Scope.metrics,
      Scope.containers,
    });
    expect(shortFingerprint('0123456789abcdef0123'), '0123-4567-89ab');
  });

  test('pairing result validation', () {
    final r = PairingResult.fromJson({
      'deviceId': 'd1',
      'token': 't' * 40,
      'scopes': ['metrics'],
      'hostId': link.hostId,
    });
    expect(r.scopes, {Scope.metrics});
    expect(
      () => PairingResult.fromJson({
        'deviceId': 'd',
        'token': 'short',
        'hostId': 'h',
      }),
      throwsFormatException,
    );
  });

  test('snapshot carries host id when present', () {
    final json = {
      'schema': 1,
      'collectedAt': '2026-12-01T00:00:00Z',
      'hostId': link.hostId,
    };
    expect(HostSnapshot.fromJson(json).hostId, link.hostId);
    expect(
      HostSnapshot.fromJson(HostSnapshot.fromJson(json).toJson()).hostId,
      link.hostId,
    );
  });
}
