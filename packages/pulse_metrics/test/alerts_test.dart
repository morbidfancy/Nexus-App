import 'dart:convert';

import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 1, 10);

ContainerInfo c(String name, String state, {String status = 'Up'}) =>
    ContainerInfo(
      name: name,
      image: name,
      state: state,
      status: status,
      health: status.contains('(unhealthy)')
          ? const Measured('unhealthy')
          : const Unsupported('none'),
      composeProject: null,
      cpuPercent: const Unsupported('none'),
      memoryBytes: const Unsupported('none'),
      memoryLimitBytes: const Unsupported('none'),
      restartCount: const Unsupported('none'),
    );

HostSnapshot snap({
  int memUsed = 40,
  int diskUsed = 50,
  List<ContainerInfo>? containers,
}) => HostSnapshot(
  agentVersion: '0.3.0',
  collectedAt: t0,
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
  memory: MemoryMetrics(
    totalBytes: const Measured(100),
    usedBytes: Measured(memUsed),
    availableBytes: Measured(100 - memUsed),
    swapTotalBytes: const Measured(0),
    swapUsedBytes: const Measured(0),
  ),
  storage: Measured([
    MountUsage(
      mountPoint: '/srv',
      device: 'sda',
      fsType: 'ext4',
      totalBytes: 100,
      usedBytes: diskUsed,
      availableBytes: 100 - diskUsed,
    ),
  ]),
  network: const Measured([]),
  gpu: const Unsupported('x'),
  diskHealth: const Unsupported('x'),
  containers: containers == null
      ? const Unsupported('off')
      : Measured(containers),
);

DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

void main() {
  test('a threshold alerts once after the sustain time, then resolves', () {
    final e = AlertEngine();
    expect(e.evaluate(snap(memUsed: 95), at(0)), isEmpty);
    expect(e.evaluate(snap(memUsed: 95), at(4)), isEmpty);
    final fired = e.evaluate(snap(memUsed: 96), at(5));
    expect(fired.single.message, 'nexus: Memory 96% used');
    expect(e.active.single.since, at(0));
    expect(e.evaluate(snap(memUsed: 97), at(6)), isEmpty);
    final resolved = e.evaluate(snap(), at(7));
    expect(resolved.single.event.kind, AlertEventKind.resolved);
    expect(e.active, isEmpty);
  });

  test('a short spike stays quiet', () {
    final e = AlertEngine();
    e.evaluate(snap(diskUsed: 95), at(0));
    e.evaluate(snap(), at(2));
    expect(e.evaluate(snap(diskUsed: 95), at(5)), isEmpty);
    expect(e.history, isEmpty);
  });

  test('containers: stopped after running, unhealthy, muted, one-shot', () {
    final e = AlertEngine(rules: const AlertRules(sustainMinutes: 0));
    // At start, a job that already exited is not an alert.
    expect(
      e.evaluate(
        snap(containers: [c('radarr', 'running'), c('job', 'exited')]),
        at(0),
      ),
      isEmpty,
    );
    final stopped = e.evaluate(
      snap(containers: [c('radarr', 'exited'), c('job', 'exited')]),
      at(1),
    );
    expect(stopped.single.message, 'nexus: Container radarr stopped');
    final back = e.evaluate(
      snap(
        containers: [
          c('radarr', 'running', status: 'Up (unhealthy)'),
          c('job', 'exited'),
        ],
      ),
      at(2),
    );
    expect(back.map((n) => n.event.title), [
      'Container radarr unhealthy',
      'Resolved: Container radarr stopped',
    ]);

    e.rules = const AlertRules(sustainMinutes: 0, mutedContainers: {'radarr'});
    final muted = e.evaluate(
      snap(containers: [c('radarr', 'running', status: 'Up (unhealthy)')]),
      at(3),
    );
    expect(muted.single.event.kind, AlertEventKind.resolved);
  });

  test('bursts are capped and summarized later', () {
    final e = AlertEngine(
      rules: const AlertRules(sustainMinutes: 0),
      burstLimit: 2,
    );
    final names = ['a', 'b', 'c', 'd', 'e'];
    e.evaluate(
      snap(containers: [for (final n in names) c(n, 'running')]),
      at(0),
    );
    final burst = e.evaluate(
      snap(containers: [for (final n in names) c(n, 'exited')]),
      at(1),
    );
    expect(burst.length, 2);
    expect(e.active.length, 5);
    final later = e.evaluate(
      snap(containers: [for (final n in names) c(n, 'exited')]),
      at(12),
    );
    expect(later.single.event.kind, AlertEventKind.suppressed);
    expect(later.single.event.title, startsWith('3 alerts'));
  });

  test('delivery results are recorded in the history', () {
    final e = AlertEngine(rules: const AlertRules(sustainMinutes: 0));
    final n = e.evaluate(snap(diskUsed: 99), at(0)).single;
    e.delivered(n, false);
    expect(e.history.single.delivered, isFalse);
  });

  test('rules validate and parse defensively', () {
    expect(const AlertRules(diskPercent: 20).validate(), isNotNull);
    expect(const AlertRules().validate(), isNull);
    final parsed = AlertRules.fromJson({
      'diskPercent': null,
      'memoryPercent': 150,
      'sustainMinutes': 'x',
      'mutedContainers': ['a', 3, ''],
    });
    expect(parsed.diskPercent, isNull);
    expect(parsed.memoryPercent, 90);
    expect(parsed.sustainMinutes, 5);
    expect(parsed.mutedContainers, {'a'});
  });

  test('report round trips', () {
    final e = AlertEngine(rules: const AlertRules(sustainMinutes: 0));
    e.evaluate(snap(diskUsed: 99), at(0));
    final report = AlertsReport(
      rules: e.rules,
      active: e.active,
      history: e.history,
      deliveryConfigured: true,
      lastDeliveryError: 'HTTP 403',
      rulesEditable: true,
    );
    final back = AlertsReport.fromJson(
      jsonDecode(jsonEncode(report.toJson())),
    )!;
    expect(back.active.single.key, 'disk:/srv');
    expect(back.history.single.kind, AlertEventKind.fired);
    expect(back.lastDeliveryError, 'HTTP 403');
    expect(back.rulesEditable, isTrue);
  });
}
