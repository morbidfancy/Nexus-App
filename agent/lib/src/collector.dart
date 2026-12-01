import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pulse_metrics/pulse_metrics.dart';

import 'parsers.dart';
import 'version.dart';

/// Reads files; returns null when a file is missing or unreadable.
typedef FileReader = Future<String?> Function(String path);

/// Runs `df -P -k` on the given paths and returns stdout, or null on failure.
typedef DfRunner = Future<String?> Function(List<String> paths);

Future<String?> readFileOrNull(String path) async {
  try {
    return await File(path).readAsString();
  } on FileSystemException {
    return null;
  }
}

/// Runs df with a timeout so a stale network mount cannot hang the agent.
Future<String?> runDf(List<String> paths) async {
  if (paths.isEmpty) return '';
  try {
    final process = await Process.start('df', ['-P', '-k', '--', ...paths]);
    final out = process.stdout.transform(utf8.decoder).join();
    unawaited(process.stderr.drain<void>());
    final code = await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    // df exits 1 when one path fails but still prints the others.
    return code == -1 ? null : await out;
  } on ProcessException {
    return null;
  }
}

class CollectorPaths {
  const CollectorPaths({
    this.procRoot = '/proc',
    this.sysRoot = '/sys',
    this.hostRoot = '/',
  });

  /// Host /proc. In a container, mount the host's /proc here read-only.
  final String procRoot;

  /// Host /sys, for interface state.
  final String sysRoot;

  /// Host root filesystem, for os-release and mount usage.
  final String hostRoot;

  String host(String path) => hostRoot == '/'
      ? path
      : '${hostRoot.replaceFirst(RegExp(r'/+$'), '')}$path';
}

/// Collects host snapshots. Keeps the previous sample to compute CPU
/// utilization and network rates; the first snapshot reports those as
/// unavailable rather than guessing.
class Collector {
  Collector({
    required this.paths,
    required this.interval,
    this.includeMounts = const {},
    RegExp? excludeInterfaces,
    FileReader? readFile,
    DfRunner? df,
    DateTime Function()? clock,
    this.containers,
  }) : excludeInterfaces =
           excludeInterfaces ?? RegExp(r'^(veth|br-|docker\d|cni|flannel)'),
       _read = readFile ?? readFileOrNull,
       _df = df ?? runDf,
       _clock = clock ?? DateTime.now;

  final CollectorPaths paths;
  final Duration interval;
  final Set<String> includeMounts;

  /// Latest container list, collected on its own schedule; null when
  /// container monitoring is disabled.
  final Metric<List<ContainerInfo>> Function()? containers;
  final RegExp excludeInterfaces;
  final FileReader _read;
  final DfRunner _df;
  final DateTime Function() _clock;

  CpuTimes? _prevCpu;
  Map<String, ({int rx, int tx})>? _prevNet;
  DateTime? _prevNetAt;

  static const _notCollected = 'Not collected by agent $agentVersion';
  static const _warmingUp = 'Warming up: needs two samples';

  Future<HostSnapshot> collect() async {
    final now = _clock().toUtc();
    final p = paths.procRoot;
    final results = await Future.wait([
      _read('$p/stat'),
      _read('$p/meminfo'),
      _read('$p/loadavg'),
      _read('$p/uptime'),
      _read('$p/sys/kernel/hostname'),
      _read('$p/sys/kernel/osrelease'),
      _read(paths.host('/etc/os-release')),
      // pid 1 is in the host's namespaces when the host /proc is mounted.
      _read('$p/1/net/dev'),
      _read('$p/1/mounts'),
    ]);
    final [
      stat,
      meminfo,
      loadavg,
      uptime,
      hostname,
      kernel,
      osRelease,
      netDev,
      mounts,
    ] = results;

    return HostSnapshot(
      agentVersion: agentVersion,
      collectedAt: now,
      intervalSeconds: interval.inSeconds,
      host: HostInfo(
        hostname: _str(hostname?.trim(), 'Hostname not readable'),
        os: _str(
          osRelease == null ? null : parseOsRelease(osRelease),
          'os-release not readable',
        ),
        kernel: _str(kernel?.trim(), 'Kernel release not readable'),
        uptimeSeconds: _val(
          uptime == null ? null : parseUptime(uptime),
          'Uptime not readable',
        ),
      ),
      cpu: _cpu(stat, loadavg),
      memory: _memory(meminfo),
      storage: await _storage(mounts),
      network: await _network(netDev, now),
      gpu: const Unsupported(_notCollected),
      diskHealth: const Unsupported(_notCollected),
      containers:
          containers?.call() ??
          const Unsupported(
            'Container monitoring is not enabled on this agent',
          ),
    );
  }

  CpuMetrics _cpu(String? stat, String? loadavg) {
    final parsed = stat == null ? null : parseProcStat(stat);
    Metric<double> utilization;
    if (parsed == null) {
      utilization = const NotAvailable('/proc/stat not readable');
    } else {
      final prev = _prevCpu;
      final value = prev == null ? null : cpuUtilization(prev, parsed.times);
      utilization = prev == null
          ? const NotAvailable(_warmingUp)
          : _val(value, 'CPU counters did not advance');
      _prevCpu = parsed.times;
    }
    final load = loadavg == null ? null : parseLoadavg(loadavg);
    return CpuMetrics(
      cores: parsed == null || parsed.cores == 0
          ? const NotAvailable('/proc/stat not readable')
          : Measured(parsed.cores),
      utilizationPercent: utilization,
      load: load == null
          ? const NotAvailable('/proc/loadavg not readable')
          : Measured(LoadAverage(load.one, load.five, load.fifteen)),
      temperatureCelsius: const Unsupported(_notCollected),
    );
  }

  MemoryMetrics _memory(String? meminfo) {
    final m = meminfo == null ? const <String, int>{} : parseMeminfo(meminfo);
    final total = m['MemTotal'];
    final available = m['MemAvailable'];
    final swapTotal = m['SwapTotal'];
    final swapFree = m['SwapFree'];
    const missing = '/proc/meminfo not readable';
    return MemoryMetrics(
      totalBytes: _val(total, missing),
      availableBytes: _val(available, 'MemAvailable not reported by kernel'),
      usedBytes: _val(
        total != null && available != null ? total - available : null,
        'MemAvailable not reported by kernel',
      ),
      swapTotalBytes: _val(swapTotal, missing),
      swapUsedBytes: _val(
        swapTotal != null && swapFree != null ? swapTotal - swapFree : null,
        missing,
      ),
    );
  }

  Future<Metric<List<MountUsage>>> _storage(String? mountsText) async {
    if (mountsText == null) {
      return const NotAvailable('Mount table not readable');
    }
    final mounts = parseMounts(mountsText, include: includeMounts);
    if (mounts.isEmpty) return const Measured([]);
    final out = await _df([for (final m in mounts) paths.host(m.mountPoint)]);
    if (out == null) return const NotAvailable('df failed or timed out');
    final rows = parseDf(out);
    final usage = <MountUsage>[];
    for (final (i, m) in mounts.indexed) {
      final row = i < rows.length ? rows[i] : null;
      if (row == null) continue;
      usage.add(
        MountUsage(
          mountPoint: m.mountPoint,
          device: m.device,
          fsType: m.fsType,
          totalBytes: row.totalBytes,
          usedBytes: row.usedBytes,
          availableBytes: row.availableBytes,
        ),
      );
    }
    return Measured(usage);
  }

  Future<Metric<List<InterfaceMetrics>>> _network(
    String? netDev,
    DateTime now,
  ) async {
    if (netDev == null) return const NotAvailable('/proc/net/dev not readable');
    final counters = parseNetDev(netDev)
      ..removeWhere((name, _) => excludeInterfaces.hasMatch(name));
    final prev = _prevNet;
    final elapsed = _prevNetAt == null ? null : now.difference(_prevNetAt!);
    final names = counters.keys.toList()..sort();
    final ifaces = <InterfaceMetrics>[];
    for (final name in names) {
      final c = counters[name]!;
      final before = prev?[name];
      Metric<double> rateOf(int Function(({int rx, int tx})) pick) {
        if (before == null || elapsed == null) {
          return const NotAvailable(_warmingUp);
        }
        return _val(rate(pick(before), pick(c), elapsed), 'Counter reset');
      }

      final sys = paths.sysRoot;
      final up = parseInterfaceUp(
        await _read('$sys/class/net/$name/operstate'),
        await _read('$sys/class/net/$name/flags'),
      );
      ifaces.add(
        InterfaceMetrics(
          name: name,
          up: _val(up, 'Interface state not readable'),
          rxBytesPerSecond: rateOf((x) => x.rx),
          txBytesPerSecond: rateOf((x) => x.tx),
        ),
      );
    }
    _prevNet = counters;
    _prevNetAt = now;
    return Measured(ifaces);
  }

  static Metric<T> _val<T extends Object>(T? v, String reason) =>
      v == null ? NotAvailable(reason) : Measured(v);

  static Metric<String> _str(String? v, String reason) =>
      v == null || v.isEmpty ? NotAvailable(reason) : Measured(v);
}
