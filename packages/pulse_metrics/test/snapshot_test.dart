import 'dart:convert';

import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

HostSnapshot sample() => HostSnapshot(
  agentVersion: '0.1.0',
  collectedAt: DateTime.utc(2026, 12, 1, 10),
  intervalSeconds: 10,
  host: const HostInfo(
    hostname: Measured('nexus'),
    os: Measured('Debian GNU/Linux 12'),
    kernel: Measured('6.1.0'),
    uptimeSeconds: Measured(86400),
  ),
  cpu: const CpuMetrics(
    cores: Measured(8),
    utilizationPercent: Measured(12.5),
    load: Measured(LoadAverage(0.5, 0.4, 0.3)),
    temperatureCelsius: Unsupported('No sensor'),
  ),
  memory: const MemoryMetrics(
    totalBytes: Measured(16000),
    usedBytes: Measured(4000),
    availableBytes: Measured(12000),
    swapTotalBytes: Measured(0),
    swapUsedBytes: Measured(0),
  ),
  storage: const Measured([
    MountUsage(
      mountPoint: '/',
      device: '/dev/sda1',
      fsType: 'ext4',
      totalBytes: 1000,
      usedBytes: 250,
      availableBytes: 750,
    ),
  ]),
  network: const Measured([
    InterfaceMetrics(
      name: 'eth0',
      up: Measured(true),
      rxBytesPerSecond: Measured(100),
      txBytesPerSecond: Measured(50),
    ),
    InterfaceMetrics(
      name: 'lo',
      up: Measured(true),
      rxBytesPerSecond: Measured(999),
      txBytesPerSecond: Measured(999),
    ),
    InterfaceMetrics(
      name: 'tailscale0',
      up: Measured(true),
      rxBytesPerSecond: NotAvailable('Warming up'),
      txBytesPerSecond: NotAvailable('Warming up'),
    ),
  ]),
  gpu: const Unsupported('Not collected by agent v1'),
  diskHealth: const Unsupported('Not collected by agent v1'),
);

void main() {
  test('round trips through JSON', () {
    final back = HostSnapshot.fromJson(
      jsonDecode(jsonEncode(sample().toJson())),
    );
    expect(back.host.hostname.valueOrNull, 'nexus');
    expect(back.cpu.cores.valueOrNull, 8);
    expect(back.cpu.load.valueOrNull!.five, 0.4);
    expect(back.cpu.temperatureCelsius, isA<Unsupported<double>>());
    expect(back.storage.valueOrNull!.single.utilizationPercent, 25);
    expect(back.memory.utilizationPercent, 25);
    expect(back.memory.swapUtilizationPercent, isNull);
    expect(back.gpu, isA<Unsupported<String>>());
    expect(back.collectedAt, DateTime.utc(2026, 12, 1, 10));
  });

  test('total throughput skips loopback and unmeasured interfaces', () {
    expect(sample().totalThroughput, (rx: 100.0, tx: 50.0));
  });

  test('malformed metrics become unavailable, never values', () {
    final json = sample().toJson();
    (json['cpu']! as Map)['cores'] = {'state': 'ok', 'value': 'eight'};
    (json['cpu']! as Map)['utilizationPercent'] = {
      'state': 'ok',
      'value': double.nan,
    };
    (json['memory']! as Map).remove('totalBytes');
    (json['host']! as Map)['os'] = {'state': 'weird'};
    final back = HostSnapshot.fromJson(json);
    expect(back.cpu.cores, isA<NotAvailable<int>>());
    expect(back.cpu.utilizationPercent, isA<NotAvailable<double>>());
    expect(back.memory.totalBytes, isA<NotAvailable<int>>());
    expect(back.memory.utilizationPercent, isNull);
    expect(back.host.os, isA<NotAvailable<String>>());
  });

  test('bad list entries are dropped, not invented', () {
    final json = sample().toJson();
    json['storage'] = {
      'state': 'ok',
      'value': [
        {
          'mountPoint': '/',
          'totalBytes': 10,
          'usedBytes': 5,
          'availableBytes': 5,
        },
        {
          'mountPoint': '/bad',
          'totalBytes': -1,
          'usedBytes': 0,
          'availableBytes': 0,
        },
        'x',
      ],
    };
    expect(HostSnapshot.fromJson(json).storage.valueOrNull!.length, 1);
  });

  test('rejects non-snapshots and newer schemas', () {
    expect(() => HostSnapshot.fromJson('x'), throwsFormatException);
    expect(
      () => HostSnapshot.fromJson(<String, Object?>{}),
      throwsFormatException,
    );
    expect(
      () => HostSnapshot.fromJson({...sample().toJson(), 'schema': 99}),
      throwsA(isA<UnsupportedSnapshotVersion>()),
    );
  });

  group('containers', () {
    ContainerInfo c(String name, String state, {String? health}) =>
        ContainerInfo(
          name: name,
          image: 'img',
          state: state,
          status: state == 'running' ? 'Up 1 hour' : 'Exited (1) 2 hours ago',
          health: health == null
              ? const Unsupported('No health check')
              : Measured(health),
          composeProject: 'media',
          cpuPercent: const Measured(1.5),
          memoryBytes: const Measured(1024),
          memoryLimitBytes: const Measured(4096),
          restartCount: const Unsupported('Needs inspect'),
        );

    test('round trip and counts', () {
      final snap = HostSnapshot.fromJson({
        ...sample().toJson(),
        'containers': {
          'state': 'ok',
          'value': [
            c('a', 'running', health: 'healthy').toJson(),
            c('b', 'running', health: 'unhealthy').toJson(),
            c('c', 'exited').toJson(),
            c('d', 'restarting').toJson(),
            {'name': '', 'state': 'running'},
          ],
        },
      });
      final list = snap.containers.valueOrNull!;
      expect(list.length, 4);
      final counts = ContainerCounts.of(list);
      expect(counts.total, 4);
      expect(counts.running, 2);
      expect(counts.stopped, 1);
      expect(counts.unhealthy, 1);
      expect(counts.restarting, 1);
      expect(list.first.composeProject, 'media');
      expect(list.first.restartCount, isA<Unsupported<int>>());
    });

    test('containers survive toJson and fromJson', () {
      final original = HostSnapshot(
        agentVersion: '0.1.0',
        collectedAt: DateTime.utc(2026),
        intervalSeconds: 10,
        host: sample().host,
        cpu: sample().cpu,
        memory: sample().memory,
        storage: sample().storage,
        network: sample().network,
        gpu: sample().gpu,
        diskHealth: sample().diskHealth,
        containers: Measured([c('a', 'running', health: 'healthy')]),
      );
      final back = HostSnapshot.fromJson(
        jsonDecode(jsonEncode(original.toJson())),
      );
      expect(back.containers.valueOrNull!.single.name, 'a');
      expect(back.containers.valueOrNull!.single.health.valueOrNull, 'healthy');
      expect(
        HostSnapshot.fromJson(jsonDecode(jsonEncode(sample().toJson())))
            .containers,
        isA<Unsupported<List<ContainerInfo>>>(),
      );
    });

    test('older agents without the field read as unsupported', () {
      final json = sample().toJson()..remove('containers');
      expect(
        HostSnapshot.fromJson(json).containers,
        isA<Unsupported<List<ContainerInfo>>>(),
      );
    });
  });
}
