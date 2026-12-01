import 'dart:io';

import 'package:nexus_pulse_agent/agent.dart';
import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

void main() {
  group('with fake host files', () {
    late Map<String, String> files;
    late DateTime now;
    late List<List<String>> dfCalls;

    Collector make() => Collector(
      paths: const CollectorPaths(
        procRoot: '/host/proc',
        sysRoot: '/host/sys',
        hostRoot: '/hostfs',
      ),
      interval: const Duration(seconds: 10),
      readFile: (p) async => files[p],
      df: (paths) async {
        dfCalls.add(paths);
        return 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
            '/dev/sda1 1000 250 750 25% /hostfs\n';
      },
      clock: () => now,
    );

    setUp(() {
      now = DateTime.utc(2026, 12, 1, 10);
      dfCalls = [];
      files = {
        '/host/proc/stat':
            'cpu  100 0 50 800 50 0 0 0\ncpu0 100 0 50 800 50 0 0 0\n',
        '/host/proc/meminfo': 'MemTotal: 1000 kB\nMemAvailable: 750 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n',
        '/host/proc/loadavg': '0.1 0.2 0.3 1/2 3',
        '/host/proc/uptime': '3600.5 100',
        '/host/proc/sys/kernel/hostname': 'nexus\n',
        '/host/proc/sys/kernel/osrelease': '6.1.0\n',
        '/hostfs/etc/os-release': 'PRETTY_NAME="Debian GNU/Linux 12"\n',
        '/host/proc/1/net/dev': 'h\nh\n eth0: 1000 0 0 0 0 0 0 0 500 0 0 0 0 0 0 0\n veth1: 1 0 0 0 0 0 0 0 1 0 0 0 0 0 0 0\n',
        '/host/proc/1/mounts':
            '/dev/sda1 / ext4 rw 0 0\ntmpfs /run tmpfs rw 0 0\n',
        '/host/sys/class/net/eth0/operstate': 'up\n',
      };
    });

    test('first sample: rates are warming up, nothing invented', () async {
      final s = await make().collect();
      expect(s.host.hostname.valueOrNull, 'nexus');
      expect(s.host.os.valueOrNull, 'Debian GNU/Linux 12');
      expect(s.host.uptimeSeconds.valueOrNull, 3600);
      expect(s.cpu.cores.valueOrNull, 1);
      expect(s.cpu.utilizationPercent, isA<NotAvailable<double>>());
      expect(s.memory.utilizationPercent, 25);
      expect(s.storage.valueOrNull!.single.mountPoint, '/');
      expect(dfCalls.single, ['/hostfs/']);
      final eth0 = s.network.valueOrNull!.single;
      expect(eth0.name, 'eth0');
      expect(eth0.up.valueOrNull, isTrue);
      expect(eth0.rxBytesPerSecond, isA<NotAvailable<double>>());
      expect(s.cpu.temperatureCelsius, isA<Unsupported<double>>());
      expect(s.gpu, isA<Unsupported<String>>());
    });

    test('second sample: CPU utilization and network rates', () async {
      final c = make();
      await c.collect();
      files['/host/proc/stat'] =
          'cpu  150 0 100 850 50 0 0 0\ncpu0 150 0 100 850 50 0 0 0\n';
      files['/host/proc/1/net/dev'] =
          'h\nh\n eth0: 21000 0 0 0 0 0 0 0 10500 0 0 0 0 0 0 0\n';
      now = now.add(const Duration(seconds: 10));
      final s = await c.collect();
      expect(s.cpu.utilizationPercent.valueOrNull, closeTo(66.67, 0.01));
      final eth0 = s.network.valueOrNull!.single;
      expect(eth0.rxBytesPerSecond.valueOrNull, 2000);
      expect(eth0.txBytesPerSecond.valueOrNull, 1000);
    });

    test('missing files become unavailable with reasons', () async {
      files.clear();
      final s = await make().collect();
      expect(s.host.hostname, isA<NotAvailable<String>>());
      expect(s.memory.totalBytes, isA<NotAvailable<int>>());
      expect(s.storage, isA<NotAvailable<List<MountUsage>>>());
      expect(s.network, isA<NotAvailable<List<InterfaceMetrics>>>());
    });

    test('df failure makes storage unavailable', () async {
      final c = Collector(
        paths: const CollectorPaths(
          procRoot: '/host/proc',
          hostRoot: '/hostfs',
        ),
        interval: const Duration(seconds: 10),
        readFile: (p) async => files[p],
        df: (_) async => null,
      );
      expect(
        (await c.collect()).storage,
        isA<NotAvailable<List<MountUsage>>>(),
      );
    });
  });

  test('reads this Linux machine without errors', () async {
    final c = Collector(
      paths: const CollectorPaths(),
      interval: const Duration(seconds: 2),
    );
    await c.collect();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final s = await c.collect();
    expect(s.cpu.cores.valueOrNull, greaterThan(0));
    expect(s.memory.totalBytes.valueOrNull, greaterThan(0));
    expect(s.host.kernel.valueOrNull, isNotEmpty);
    expect(s.host.uptimeSeconds.valueOrNull, greaterThan(0));
    final util = s.cpu.utilizationPercent.valueOrNull;
    if (util != null) expect(util, inInclusiveRange(0, 100));
  }, skip: Platform.isLinux ? false : 'Linux only');
}
