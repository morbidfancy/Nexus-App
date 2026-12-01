import 'dart:convert';
import 'dart:io';

import 'package:nexus_pulse_agent/agent.dart';
import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

final token = 'a' * 40;

Future<AgentConfig> cfg(
  Map<String, String> env, {
  Map<String, String> files = const {},
}) => AgentConfig.fromEnvironment(env, readFile: (p) async => files[p]);

HostSnapshot snapshot() => HostSnapshot(
  agentVersion: agentVersion,
  collectedAt: DateTime.utc(2026),
  intervalSeconds: 10,
  host: const HostInfo(
    hostname: Measured('nexus'),
    os: NotAvailable('x'),
    kernel: NotAvailable('x'),
    uptimeSeconds: NotAvailable('x'),
  ),
  cpu: const CpuMetrics(
    cores: Measured(4),
    utilizationPercent: NotAvailable('x'),
    load: NotAvailable('x'),
    temperatureCelsius: Unsupported('x'),
  ),
  memory: const MemoryMetrics(
    totalBytes: NotAvailable('x'),
    usedBytes: NotAvailable('x'),
    availableBytes: NotAvailable('x'),
    swapTotalBytes: NotAvailable('x'),
    swapUsedBytes: NotAvailable('x'),
  ),
  storage: const Measured([]),
  network: const Measured([]),
  gpu: const Unsupported('x'),
  diskHealth: const Unsupported('x'),
);

void main() {
  group('config', () {
    test('requires a long token', () async {
      await expectLater(cfg({}), throwsA(isA<ConfigError>()));
      await expectLater(
        cfg({'NEXUS_AGENT_TOKEN': 'short'}),
        throwsA(isA<ConfigError>()),
      );
    });

    test('reads the token from a file', () async {
      final c = await cfg(
        {'NEXUS_AGENT_TOKEN_FILE': '/run/secrets/t'},
        files: {'/run/secrets/t': '$token\n'},
      );
      expect(c.token, token);
    });

    test(
      'defaults to localhost and refuses all interfaces unless opted in',
      () async {
        expect(
          (await cfg({'NEXUS_AGENT_TOKEN': token})).bindAddress,
          '127.0.0.1',
        );
        await expectLater(
          cfg({'NEXUS_AGENT_TOKEN': token, 'NEXUS_AGENT_BIND': '0.0.0.0'}),
          throwsA(isA<ConfigError>()),
        );
        final c = await cfg({
          'NEXUS_AGENT_TOKEN': token,
          'NEXUS_AGENT_BIND': '0.0.0.0',
          'NEXUS_AGENT_ALLOW_ALL_INTERFACES': 'true',
        });
        expect(c.bindAddress, '0.0.0.0');
      },
    );

    test('validates port and interval', () async {
      await expectLater(
        cfg({'NEXUS_AGENT_TOKEN': token, 'NEXUS_AGENT_PORT': '0'}),
        throwsA(isA<ConfigError>()),
      );
      await expectLater(
        cfg({'NEXUS_AGENT_TOKEN': token, 'NEXUS_AGENT_INTERVAL_SECONDS': '1'}),
        throwsA(isA<ConfigError>()),
      );
    });

    test('never prints the token', () async {
      final c = await cfg({
        'NEXUS_AGENT_TOKEN': token,
        'NEXUS_AGENT_MOUNTS': '/,/mnt/data',
      });
      expect(c.toString(), isNot(contains(token)));
      expect(c.includeMounts, {'/', '/mnt/data'});
    });
  });

  group('handler', () {
    HostSnapshot? latest = snapshot();
    var now = DateTime.utc(2026);
    late AgentHandler h;
    setUp(() {
      latest = snapshot();
      now = DateTime.utc(2026);
      h = AgentHandler(token: token, latest: () => latest, clock: () => now);
    });

    Future<AgentResponse> get(
      String path, {
      String? auth,
      String method = 'GET',
      String ip = '100.64.0.2',
    }) => h.handle(
      method: method,
      path: path,
      authorization: auth,
      clientAddress: ip,
    );

    test('health needs no token and reveals no host data', () async {
      final r = await get('/v1/health');
      expect(r.status, 200);
      expect(
        r.body!.keys,
        unorderedEquals(['status', 'agentVersion', 'schema', 'pairing']),
      );
      expect(r.body!['pairing'], isFalse);
    });

    test('snapshot requires the bearer token', () async {
      expect((await get('/v1/snapshot')).status, 401);
      expect((await get('/v1/snapshot', auth: 'Bearer wrong')).status, 401);
      expect((await get('/v1/snapshot', auth: 'Basic $token')).status, 401);
      final ok = await get('/v1/snapshot', auth: 'Bearer $token');
      expect(ok.status, 200);
      expect(ok.body!['schema'], snapshotSchemaVersion);
      expect(ok.headers['cache-control'], 'no-store');
    });

    test('history needs the token and a known window', () async {
      final buffer = HistoryBuffer();
      buffer.add(HistoryPoint.fromSnapshot(snapshot()));
      final windows = <Duration>[];
      h = AgentHandler(
        token: token,
        latest: () => latest,
        clock: () => now,
        history: (w) {
          windows.add(w);
          return buffer.query(w, buffer.points.last.at);
        },
      );
      Future<AgentResponse> history(String? window, {String? auth}) => h.handle(
        method: 'GET',
        path: '/v1/history',
        authorization: auth,
        clientAddress: '100.64.0.2',
        query: {'window': ?window},
      );
      expect((await history('1h')).status, 401);
      expect((await history('1y', auth: 'Bearer $token')).status, 400);
      final ok = await history(null, auth: 'Bearer $token');
      expect(ok.status, 200);
      expect(HostHistory.fromJson(ok.body)!.points.length, 1);
      await history('24h', auth: 'Bearer $token');
      expect(windows, [const Duration(hours: 1), const Duration(hours: 24)]);
    });

    test('history is absent when not kept', () async {
      final r = await get('/v1/history', auth: 'Bearer $token');
      expect(r.status, 404);
    });

    test('503 before the first sample', () async {
      latest = null;
      expect((await get('/v1/snapshot', auth: 'Bearer $token')).status, 503);
    });

    test('only GET and HEAD, plus the two pairing POSTs', () async {
      for (final m in ['PUT', 'DELETE', 'PATCH']) {
        final r = await get('/v1/snapshot', method: m, auth: 'Bearer $token');
        expect(r.status, 405, reason: m);
        expect(r.headers['allow'], 'GET, HEAD');
      }
      expect(
        (await get(
          '/v1/snapshot',
          method: 'POST',
          auth: 'Bearer $token',
        )).status,
        405,
      );
      expect(
        (await get(
          '/v1/snapshot',
          method: 'HEAD',
          auth: 'Bearer $token',
        )).status,
        200,
      );
      expect((await get('/admin')).status, 404);
      // Pairing is off without a state directory.
      expect((await get('/v1/pair', method: 'POST')).status, 404);
    });

    test('locks out an address after repeated failures', () async {
      for (var i = 0; i < 10; i++) {
        expect((await get('/v1/snapshot', auth: 'Bearer nope')).status, 401);
      }
      expect((await get('/v1/snapshot', auth: 'Bearer $token')).status, 429);
      expect(
        (await get(
          '/v1/snapshot',
          auth: 'Bearer $token',
          ip: '100.64.0.3',
        )).status,
        200,
      );
      now = now.add(const Duration(minutes: 2));
      expect((await get('/v1/snapshot', auth: 'Bearer $token')).status, 200);
    });

    test('constant-time comparison', () {
      expect(constantTimeEquals('abc', 'abc'), isTrue);
      expect(constantTimeEquals('abc', 'abd'), isFalse);
      expect(constantTimeEquals('abc', 'abcd'), isFalse);
      expect(constantTimeEquals('', 'a'), isFalse);
    });
  });

  group('pairing', () {
    late Directory dir;
    late DeviceRegistry registry;
    late AgentHandler h;
    var now = DateTime.utc(2026, 12, 1, 10);

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('agent-state');
      registry = await DeviceRegistry.open(dir.path);
      now = DateTime.utc(2026, 12, 1, 10);
      h = AgentHandler(latest: snapshot, devices: registry, clock: () => now);
    });
    tearDown(() => dir.delete(recursive: true));

    Future<AgentResponse> call(
      String method,
      String path, {
      String? auth,
      String? body,
      String ip = '100.64.0.9',
    }) => h.handle(
      method: method,
      path: path,
      authorization: auth,
      clientAddress: ip,
      body: body,
    );

    Future<PairingResult> pair({
      Set<Scope> scopes = const {Scope.metrics},
    }) async {
      final code = await registry.createEnrollment(
        deviceName: 'Pixel',
        scopes: scopes,
        now: now,
      );
      final r = await call(
        'POST',
        '/v1/pair',
        body: jsonEncode({'code': code}),
      );
      expect(r.status, 200);
      return PairingResult.fromJson(r.body);
    }

    test('health exposes the host identity for pinning', () async {
      final r = await call('GET', '/v1/health');
      expect(r.body!['hostId'], registry.hostId);
      expect(r.body!['pairing'], isTrue);
    });

    test('a code pairs once and gives a working device token', () async {
      final code = await registry.createEnrollment(
        deviceName: 'Pixel',
        scopes: {Scope.metrics},
        now: now,
      );
      final first = await call(
        'POST',
        '/v1/pair',
        body: jsonEncode({'code': code}),
      );
      final result = PairingResult.fromJson(first.body);
      expect(result.hostId, registry.hostId);
      expect(result.token.length, greaterThanOrEqualTo(32));
      final again = await call(
        'POST',
        '/v1/pair',
        body: jsonEncode({'code': code}),
      );
      expect(again.status, 403, reason: 'single use');
      final snap = await call(
        'GET',
        '/v1/snapshot',
        auth: 'Bearer ${result.token}',
      );
      expect(snap.status, 200);
      expect(snap.body!['hostId'], registry.hostId);
    });

    test('expired codes are refused', () async {
      final code = await registry.createEnrollment(
        deviceName: 'Pixel',
        scopes: {Scope.metrics},
        now: now,
      );
      now = now.add(const Duration(minutes: 11));
      expect(
        (await call(
          'POST',
          '/v1/pair',
          body: jsonEncode({'code': code}),
        )).status,
        403,
      );
    });

    test('scopes limit what a device reads', () async {
      final metricsOnly = await pair();
      final r = await call(
        'GET',
        '/v1/snapshot',
        auth: 'Bearer ${metricsOnly.token}',
      );
      expect(
        (r.body!['containers'] as Map)['reason'],
        contains('not permitted'),
      );
      final both = await pair(scopes: {Scope.metrics, Scope.containers});
      final r2 = await call(
        'GET',
        '/v1/snapshot',
        auth: 'Bearer ${both.token}',
      );
      expect(
        (r2.body!['containers'] as Map)['reason'],
        isNot(contains('not permitted')),
      );
    });

    test('a device can revoke itself; revoked tokens stop working', () async {
      final result = await pair();
      expect(
        (await call(
          'POST',
          '/v1/devices/self/revoke',
          auth: 'Bearer ${result.token}',
        )).status,
        204,
      );
      expect(
        (await call(
          'GET',
          '/v1/snapshot',
          auth: 'Bearer ${result.token}',
        )).status,
        401,
      );
    });

    test('revocation by the host CLI is picked up by the running agent', () async {
      final result = await pair();
      // A separate registry instance, like the CLI process, revokes the device.
      final cli = await DeviceRegistry.open(dir.path);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(await cli.revoke(result.deviceId), isTrue);
      expect(
        (await call(
          'GET',
          '/v1/snapshot',
          auth: 'Bearer ${result.token}',
        )).status,
        401,
      );
    });

    test('only hashes are stored on disk', () async {
      final result = await pair();
      final text = await File('${dir.path}/state.json').readAsString();
      expect(text, isNot(contains(result.token)));
      expect(text, contains(registry.hostId));
    });

    test('bad pairing requests count toward the lockout', () async {
      for (var i = 0; i < 10; i++) {
        await call('POST', '/v1/pair', body: jsonEncode({'code': 'guess$i'}));
      }
      final code = await registry.createEnrollment(
        deviceName: 'P',
        scopes: {Scope.metrics},
        now: now,
      );
      expect(
        (await call(
          'POST',
          '/v1/pair',
          body: jsonEncode({'code': code}),
        )).status,
        429,
      );
    });
  });

  group('pairing config', () {
    test('state dir alone is enough; static token optional', () async {
      final c = await AgentConfig.fromEnvironment({
        'NEXUS_AGENT_STATE_DIR': '/var/lib/agent',
        'NEXUS_AGENT_BIND': '100.64.0.5',
      }, readFile: (_) async => null);
      expect(c.token, isNull);
      expect(c.pairUrl.toString(), 'http://100.64.0.5:9465');
      expect(c.toString(), contains('pairing: on'));
    });
  });

  test('QR text renders', () {
    final q = qrText('nexuspulse://pair?x=1');
    expect(q.split('\n').length, greaterThan(10));
  });
}
