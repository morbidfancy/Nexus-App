import 'containers.dart';
import 'metric.dart';

/// Version of the snapshot format. Bump on incompatible changes; consumers
/// refuse snapshots with a newer major version.
const snapshotSchemaVersion = 1;

class UnsupportedSnapshotVersion implements Exception {
  UnsupportedSnapshotVersion(this.version);
  final Object? version;
  @override
  String toString() =>
      'Agent snapshot format $version is newer than this app supports '
      '(v$snapshotSchemaVersion). Update the app.';
}

class HostInfo {
  const HostInfo({
    required this.hostname,
    required this.os,
    required this.kernel,
    required this.uptimeSeconds,
  });

  final Metric<String> hostname;
  final Metric<String> os;
  final Metric<String> kernel;
  final Metric<int> uptimeSeconds;

  Map<String, Object?> toJson() => {
    'hostname': hostname.toJson((v) => v),
    'os': os.toJson((v) => v),
    'kernel': kernel.toJson((v) => v),
    'uptimeSeconds': uptimeSeconds.toJson((v) => v),
  };

  static HostInfo fromJson(Object? json) {
    final m = json is Map ? json : const <String, Object?>{};
    return HostInfo(
      hostname: Metric.fromJson(m['hostname'], asString),
      os: Metric.fromJson(m['os'], asString),
      kernel: Metric.fromJson(m['kernel'], asString),
      uptimeSeconds: Metric.fromJson(m['uptimeSeconds'], asInt),
    );
  }
}

class LoadAverage {
  const LoadAverage(this.one, this.five, this.fifteen);
  final double one;
  final double five;
  final double fifteen;

  Map<String, Object?> toJson() => {'1m': one, '5m': five, '15m': fifteen};

  static LoadAverage? fromJson(Object? json) {
    if (json is! Map) return null;
    final a = asDouble(json['1m']);
    final b = asDouble(json['5m']);
    final c = asDouble(json['15m']);
    return (a == null || b == null || c == null) ? null : LoadAverage(a, b, c);
  }
}

class CpuMetrics {
  const CpuMetrics({
    required this.cores,
    required this.utilizationPercent,
    required this.load,
    required this.temperatureCelsius,
  });

  final Metric<int> cores;
  final Metric<double> utilizationPercent;
  final Metric<LoadAverage> load;
  final Metric<double> temperatureCelsius;

  Map<String, Object?> toJson() => {
    'cores': cores.toJson((v) => v),
    'utilizationPercent': utilizationPercent.toJson((v) => v),
    'load': load.toJson((v) => v.toJson()),
    'temperatureCelsius': temperatureCelsius.toJson((v) => v),
  };

  static CpuMetrics fromJson(Object? json) {
    final m = json is Map ? json : const <String, Object?>{};
    return CpuMetrics(
      cores: Metric.fromJson(m['cores'], asInt),
      utilizationPercent: Metric.fromJson(m['utilizationPercent'], asDouble),
      load: Metric.fromJson(m['load'], LoadAverage.fromJson),
      temperatureCelsius: Metric.fromJson(m['temperatureCelsius'], asDouble),
    );
  }
}

class MemoryMetrics {
  const MemoryMetrics({
    required this.totalBytes,
    required this.usedBytes,
    required this.availableBytes,
    required this.swapTotalBytes,
    required this.swapUsedBytes,
  });

  final Metric<int> totalBytes;
  final Metric<int> usedBytes;
  final Metric<int> availableBytes;
  final Metric<int> swapTotalBytes;
  final Metric<int> swapUsedBytes;

  /// Derived, never stored: null unless both inputs were measured.
  double? get utilizationPercent {
    final total = totalBytes.valueOrNull;
    final used = usedBytes.valueOrNull;
    if (total == null || used == null || total <= 0) return null;
    return used / total * 100;
  }

  double? get swapUtilizationPercent {
    final total = swapTotalBytes.valueOrNull;
    final used = swapUsedBytes.valueOrNull;
    if (total == null || used == null || total <= 0) return null;
    return used / total * 100;
  }

  Map<String, Object?> toJson() => {
    'totalBytes': totalBytes.toJson((v) => v),
    'usedBytes': usedBytes.toJson((v) => v),
    'availableBytes': availableBytes.toJson((v) => v),
    'swapTotalBytes': swapTotalBytes.toJson((v) => v),
    'swapUsedBytes': swapUsedBytes.toJson((v) => v),
  };

  static MemoryMetrics fromJson(Object? json) {
    final m = json is Map ? json : const <String, Object?>{};
    return MemoryMetrics(
      totalBytes: Metric.fromJson(m['totalBytes'], asInt),
      usedBytes: Metric.fromJson(m['usedBytes'], asInt),
      availableBytes: Metric.fromJson(m['availableBytes'], asInt),
      swapTotalBytes: Metric.fromJson(m['swapTotalBytes'], asInt),
      swapUsedBytes: Metric.fromJson(m['swapUsedBytes'], asInt),
    );
  }
}

class MountUsage {
  const MountUsage({
    required this.mountPoint,
    required this.device,
    required this.fsType,
    required this.totalBytes,
    required this.usedBytes,
    required this.availableBytes,
  });

  final String mountPoint;
  final String device;
  final String fsType;
  final int totalBytes;
  final int usedBytes;
  final int availableBytes;

  double get utilizationPercent =>
      totalBytes <= 0 ? 0 : usedBytes / (usedBytes + availableBytes) * 100;

  Map<String, Object?> toJson() => {
    'mountPoint': mountPoint,
    'device': device,
    'fsType': fsType,
    'totalBytes': totalBytes,
    'usedBytes': usedBytes,
    'availableBytes': availableBytes,
  };

  static MountUsage? fromJson(Object? json) {
    if (json is! Map) return null;
    final mount = asString(json['mountPoint']);
    final total = asInt(json['totalBytes']);
    final used = asInt(json['usedBytes']);
    final avail = asInt(json['availableBytes']);
    if (mount == null || total == null || used == null || avail == null) {
      return null;
    }
    if (total < 0 || used < 0 || avail < 0) return null;
    return MountUsage(
      mountPoint: mount,
      device: asString(json['device']) ?? '',
      fsType: asString(json['fsType']) ?? '',
      totalBytes: total,
      usedBytes: used,
      availableBytes: avail,
    );
  }
}

class InterfaceMetrics {
  const InterfaceMetrics({
    required this.name,
    required this.up,
    required this.rxBytesPerSecond,
    required this.txBytesPerSecond,
  });

  final String name;
  final Metric<bool> up;
  final Metric<double> rxBytesPerSecond;
  final Metric<double> txBytesPerSecond;

  Map<String, Object?> toJson() => {
    'name': name,
    'up': up.toJson((v) => v),
    'rxBytesPerSecond': rxBytesPerSecond.toJson((v) => v),
    'txBytesPerSecond': txBytesPerSecond.toJson((v) => v),
  };

  static InterfaceMetrics? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = asString(json['name']);
    if (name == null || name.isEmpty) return null;
    return InterfaceMetrics(
      name: name,
      up: Metric.fromJson(json['up'], asBool),
      rxBytesPerSecond: Metric.fromJson(json['rxBytesPerSecond'], asDouble),
      txBytesPerSecond: Metric.fromJson(json['txBytesPerSecond'], asDouble),
    );
  }
}

List<T>? _listOf<T>(Object? raw, T? Function(Object?) decode) =>
    raw is List ? raw.map(decode).whereType<T>().toList() : null;

/// One complete reading of a host.
class HostSnapshot {
  const HostSnapshot({
    required this.agentVersion,
    required this.collectedAt,
    required this.intervalSeconds,
    required this.host,
    required this.cpu,
    required this.memory,
    required this.storage,
    required this.network,
    required this.gpu,
    required this.diskHealth,
    this.hostId,
    this.containers = const Unsupported(
      'Container monitoring is not enabled on this agent',
    ),
  });

  final String agentVersion;

  /// Identity of the host the agent runs on. The app pins it at pairing and
  /// refuses readings from a different host. Null from agents before v0.2.
  final String? hostId;
  final DateTime collectedAt;

  /// How often the agent collects; consumers use it to judge staleness.
  final int intervalSeconds;
  final HostInfo host;
  final CpuMetrics cpu;
  final MemoryMetrics memory;
  final Metric<List<MountUsage>> storage;
  final Metric<List<InterfaceMetrics>> network;

  /// Containers on the host, when the agent has container monitoring enabled.
  final Metric<List<ContainerInfo>> containers;

  /// Not collected by agent v1; always [Unsupported] for now.
  final Metric<String> gpu;
  final Metric<String> diskHealth;

  /// Sum of throughput over interfaces that are up, excluding loopback.
  /// Null unless at least one interface has measured rates.
  ({double rx, double tx})? get totalThroughput {
    final ifaces = network.valueOrNull;
    if (ifaces == null) return null;
    double rx = 0, tx = 0;
    var any = false;
    for (final i in ifaces) {
      if (i.name == 'lo' || i.up.valueOrNull == false) continue;
      final r = i.rxBytesPerSecond.valueOrNull;
      final t = i.txBytesPerSecond.valueOrNull;
      if (r == null || t == null) continue;
      rx += r;
      tx += t;
      any = true;
    }
    return any ? (rx: rx, tx: tx) : null;
  }

  Map<String, Object?> toJson() => {
    'schema': snapshotSchemaVersion,
    'agentVersion': agentVersion,
    if (hostId != null) 'hostId': hostId,
    'collectedAt': collectedAt.toUtc().toIso8601String(),
    'intervalSeconds': intervalSeconds,
    'host': host.toJson(),
    'cpu': cpu.toJson(),
    'memory': memory.toJson(),
    'storage': storage.toJson((v) => [for (final m in v) m.toJson()]),
    'network': network.toJson((v) => [for (final i in v) i.toJson()]),
    'gpu': gpu.toJson((v) => v),
    'diskHealth': diskHealth.toJson((v) => v),
    'containers': containers.toJson((v) => [for (final c in v) c.toJson()]),
  };

  /// Decodes an agent response. Throws [FormatException] when the document is
  /// not a snapshot and [UnsupportedSnapshotVersion] when it is too new.
  /// Individual malformed metrics become [NotAvailable].
  static HostSnapshot fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Snapshot must be an object');
    final schema = json['schema'];
    if (schema is! int) throw const FormatException('Missing snapshot schema');
    if (schema > snapshotSchemaVersion) {
      throw UnsupportedSnapshotVersion(schema);
    }
    final collected = asString(json['collectedAt']);
    final at = collected == null ? null : DateTime.tryParse(collected);
    if (at == null) throw const FormatException('Missing collectedAt');
    final interval = asInt(json['intervalSeconds']);
    return HostSnapshot(
      agentVersion: asString(json['agentVersion']) ?? 'unknown',
      hostId: asString(json['hostId']),
      collectedAt: at.toUtc(),
      intervalSeconds: interval == null || interval <= 0 ? 10 : interval,
      host: HostInfo.fromJson(json['host']),
      cpu: CpuMetrics.fromJson(json['cpu']),
      memory: MemoryMetrics.fromJson(json['memory']),
      storage: Metric.fromJson(
        json['storage'],
        (raw) => _listOf(raw, MountUsage.fromJson),
      ),
      network: Metric.fromJson(
        json['network'],
        (raw) => _listOf(raw, InterfaceMetrics.fromJson),
      ),
      gpu: Metric.fromJson(json['gpu'], asString),
      diskHealth: Metric.fromJson(json['diskHealth'], asString),
      // Older agents do not send this field at all.
      containers: json.containsKey('containers')
          ? Metric.fromJson(
              json['containers'],
              (raw) => _listOf(raw, ContainerInfo.fromJson),
            )
          : const Unsupported('This agent version does not report containers'),
    );
  }
}
