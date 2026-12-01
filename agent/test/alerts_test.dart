import 'dart:convert';
import 'dart:io';

import 'package:nexus_pulse_agent/agent.dart';
import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

HostSnapshot full() => HostSnapshot(
  agentVersion: agentVersion,
  collectedAt: DateTime.utc(2026),
  intervalSeconds: 10,
  host: const HostInfo(
    hostname: Measured('nexus'),
    os: Measured('Linux'),
    kernel: Measured('6'),
    uptimeSeconds: Measured(1),
  ),
  cpu: const CpuMetrics(
    cores: Measured(4),
    utilizationPercent: Measured(10),
    load: Unsupported('x'),
    temperatureCelsius: Unsupported('x'),
  ),
  memory: const MemoryMetrics(
    totalBytes: Measured(100),
    usedBytes: Measured(10),
    availableBytes: Measured(90),
    swapTotalBytes: Measured(0),
    swapUsedBytes: Measured(0),
  ),
  storage: const Measured([
    MountUsage(
      mountPoint: '/',
      device: 'sda',
      fsType: 'ext4',
      totalBytes: 100,
      usedBytes: 99,
      availableBytes: 1,
    ),
  ]),
  network: const Measured([]),
  gpu: const Unsupported('x'),
  diskHealth: const Unsupported('x'),
);

void main() {
  late Directory dir;
  late List<(String, String, bool)> sent;
  String? failure;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agent-alerts');
    sent = [];
    failure = null;
  });
  tearDown(() => dir.delete(recursive: true));

  AlertService service({bool withState = true}) => AlertService(
    stateDir: withState ? dir.path : null,
    engine: AlertEngine(rules: const AlertRules(sustainMinutes: 0)),
    notify: (title, message, {required urgent}) async {
      sent.add((title, message, urgent));
      return failure;
    },
  );

  test('notifies on a new alert and records delivery failures', () async {
    final s = service();
    await s.onSnapshot(full(), DateTime.utc(2026));
    expect(sent.single, ('Nexus alert', 'nexus: Disk / 99% full', true));
    failure = 'ntfy answered HTTP 403';
    await s.onSnapshot(full(), DateTime.utc(2026)); // already active: quiet
    expect(sent.length, 1);
    expect(s.report().history.single.delivered, isTrue);
    expect(await s.sendTest('nexus', DateTime.utc(2026)), failure);
    expect(s.report().lastDeliveryError, failure);
  });

  test('rules are validated, saved and reloaded', () async {
    final s = service();
    expect(await s.setRules('nope'), 'Not valid JSON');
    expect(await s.setRules(jsonEncode({'diskPercent': 10})), isNull);
    // Invalid values fall back to defaults on parse; validate catches
    // values that parse but are out of range.
    expect(s.engine.rules.diskPercent, 90);
    expect(
      await s.setRules(
        jsonEncode({
          'diskPercent': 95,
          'mutedContainers': ['x'],
        }),
      ),
      isNull,
    );
    final reloaded = AlertService(stateDir: dir.path);
    await reloaded.load();
    expect(reloaded.engine.rules.diskPercent, 95);
    expect(reloaded.engine.rules.mutedContainers, {'x'});
    expect(
      await service(withState: false).setRules('{}'),
      contains('no state directory'),
    );
  });

  group('endpoints', () {
    late DeviceRegistry registry;
    late AgentHandler h;

    setUp(() async {
      registry = await DeviceRegistry.open(dir.path);
      h = AgentHandler(
        latest: full,
        devices: registry,
        alerts: service(),
        clock: () => DateTime.utc(2026, 12, 1),
      );
    });

    Future<String> device(Set<Scope> scopes) async {
      final code = await registry.createEnrollment(
        deviceName: 'Pixel',
        scopes: scopes,
        now: DateTime.utc(2026, 12, 1),
      );
      final r = await h.handle(
        method: 'POST',
        path: '/v1/pair',
        authorization: null,
        clientAddress: '100.64.0.9',
        body: jsonEncode({'code': code}),
      );
      return PairingResult.fromJson(r.body).token;
    }

    Future<AgentResponse> call(
      String method,
      String path,
      String token, {
      String? body,
    }) => h.handle(
      method: method,
      path: path,
      authorization: 'Bearer $token',
      clientAddress: '100.64.0.9',
      body: body,
    );

    test('reading needs metrics; changing needs the alerts scope', () async {
      final reader = await device({Scope.metrics});
      final admin = await device({Scope.metrics, Scope.alerts});

      final report = await call('GET', '/v1/alerts', reader);
      expect(report.status, 200);
      expect(AlertsReport.fromJson(report.body)!.rulesEditable, isTrue);

      expect(
        (await call('PUT', '/v1/alerts/rules', reader, body: '{}')).status,
        403,
      );
      expect((await call('POST', '/v1/alerts/test', reader)).status, 403);

      final put = await call(
        'PUT',
        '/v1/alerts/rules',
        admin,
        body: jsonEncode({'memoryPercent': 80}),
      );
      expect(put.status, 200);
      expect(AlertsReport.fromJson(put.body)!.rules.memoryPercent, 80);
      expect(
        (await call('PUT', '/v1/alerts/rules', admin, body: '[]')).status,
        400,
      );
      expect((await call('POST', '/v1/alerts/test', admin)).status, 200);
      expect(sent.last.$2, 'nexus: test notification from Nexus Pulse');
    });

    test('other writes stay refused', () async {
      final admin = await device({Scope.metrics, Scope.alerts});
      expect((await call('PUT', '/v1/alerts', admin)).status, 405);
      expect((await call('DELETE', '/v1/alerts/rules', admin)).status, 405);
      expect((await call('POST', '/v1/alerts/rules', admin)).status, 405);
    });
  });

  test('ntfy notifier posts title, priority, tags, token and body', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final seen = <Map<String, String?>>[];
    server.listen((r) async {
      seen.add({
        'method': r.method,
        'path': r.uri.path,
        'title': r.headers.value('title'),
        'priority': r.headers.value('priority'),
        'tags': r.headers.value('tags'),
        'auth': r.headers.value('authorization'),
        'body': await utf8.decodeStream(r),
      });
      r.response.statusCode = seen.length == 1 ? 200 : 403;
      await r.response.close();
    });
    final notify = ntfyNotifier(
      Uri.parse('http://127.0.0.1:${server.port}/nexus-alerts'),
      token: 'tk_secret',
    );
    expect(
      await notify('Nexus alert', 'nexus: Disk / 99% full', urgent: true),
      isNull,
    );
    expect(seen.single, {
      'method': 'POST',
      'path': '/nexus-alerts',
      'title': 'Nexus alert',
      'priority': 'high',
      'tags': 'warning',
      'auth': 'Bearer tk_secret',
      'body': 'nexus: Disk / 99% full',
    });
    final error = await notify('t', 'm', urgent: false);
    expect(error, 'ntfy answered HTTP 403');
    expect(error, isNot(contains('nexus-alerts')));
  });

  test('config: ntfy topic URL and token file; neither is printed', () async {
    final c = await AgentConfig.fromEnvironment({
      'NEXUS_AGENT_TOKEN': 'a' * 40,
      'NEXUS_AGENT_NTFY_URL': 'https://ntfy.example.com/secret-topic',
      'NEXUS_AGENT_NTFY_TOKEN_FILE': '/run/secrets/ntfy',
    }, readFile: (_) async => 'tk_abc\n');
    expect(c.ntfyUrl!.path, '/secret-topic');
    expect(c.ntfyToken, 'tk_abc');
    expect(c.toString(), contains('alerts to ntfy: on'));
    expect(c.toString(), isNot(contains('secret-topic')));
    expect(c.toString(), isNot(contains('tk_abc')));
    await expectLater(
      AgentConfig.fromEnvironment({
        'NEXUS_AGENT_TOKEN': 'a' * 40,
        'NEXUS_AGENT_NTFY_URL': 'https://ntfy.example.com/',
      }, readFile: (_) async => null),
      throwsA(isA<ConfigError>()),
    );
  });
}
