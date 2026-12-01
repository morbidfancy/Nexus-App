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

    AgentResponse get(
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

    test('health needs no token and reveals no host data', () {
      final r = get('/v1/health');
      expect(r.status, 200);
      expect(
        r.body!.keys,
        unorderedEquals(['status', 'agentVersion', 'schema']),
      );
    });

    test('snapshot requires the bearer token', () {
      expect(get('/v1/snapshot').status, 401);
      expect(get('/v1/snapshot', auth: 'Bearer wrong').status, 401);
      expect(get('/v1/snapshot', auth: 'Basic $token').status, 401);
      final ok = get('/v1/snapshot', auth: 'Bearer $token');
      expect(ok.status, 200);
      expect(ok.body!['schema'], snapshotSchemaVersion);
      expect(ok.headers['cache-control'], 'no-store');
    });

    test('503 before the first sample', () {
      latest = null;
      expect(get('/v1/snapshot', auth: 'Bearer $token').status, 503);
    });

    test('only GET and HEAD; unknown paths are 404', () {
      for (final m in ['POST', 'PUT', 'DELETE', 'PATCH']) {
        final r = get('/v1/snapshot', method: m, auth: 'Bearer $token');
        expect(r.status, 405, reason: m);
        expect(r.headers['allow'], 'GET, HEAD');
      }
      expect(
        get('/v1/snapshot', method: 'HEAD', auth: 'Bearer $token').status,
        200,
      );
      expect(get('/admin').status, 404);
    });

    test('locks out an address after repeated failures', () {
      for (var i = 0; i < 10; i++) {
        expect(get('/v1/snapshot', auth: 'Bearer nope').status, 401);
      }
      expect(get('/v1/snapshot', auth: 'Bearer $token').status, 429);
      expect(
        get('/v1/snapshot', auth: 'Bearer $token', ip: '100.64.0.3').status,
        200,
      );
      now = now.add(const Duration(minutes: 2));
      expect(get('/v1/snapshot', auth: 'Bearer $token').status, 200);
    });

    test('constant-time comparison', () {
      expect(constantTimeEquals('abc', 'abc'), isTrue);
      expect(constantTimeEquals('abc', 'abd'), isFalse);
      expect(constantTimeEquals('abc', 'abcd'), isFalse);
      expect(constantTimeEquals('', 'a'), isFalse);
    });
  });
}
