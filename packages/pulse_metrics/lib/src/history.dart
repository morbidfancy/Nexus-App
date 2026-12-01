import 'metric.dart';
import 'snapshot.dart';

/// One history sample. Values are null when the agent could not measure
/// them at that time.
class HistoryPoint {
  const HistoryPoint({
    required this.at,
    this.cpuPercent,
    this.memoryPercent,
    this.diskPercent,
    this.rxBytesPerSecond,
    this.txBytesPerSecond,
  });

  /// Reduces a snapshot to the values kept in history: CPU, memory, the
  /// fullest mount, and network throughput summed over all interfaces
  /// except loopback.
  factory HistoryPoint.fromSnapshot(HostSnapshot s) {
    final total = s.memory.totalBytes.valueOrNull;
    final used = s.memory.usedBytes.valueOrNull;
    double? disk;
    for (final m in s.storage.valueOrNull ?? const <MountUsage>[]) {
      if (m.totalBytes <= 0) continue;
      final p = m.usedBytes * 100 / m.totalBytes;
      if (disk == null || p > disk) disk = p;
    }
    double? rx;
    double? tx;
    for (final i in s.network.valueOrNull ?? const <InterfaceMetrics>[]) {
      if (i.name == 'lo') continue;
      if (i.rxBytesPerSecond.valueOrNull case final v?) rx = (rx ?? 0) + v;
      if (i.txBytesPerSecond.valueOrNull case final v?) tx = (tx ?? 0) + v;
    }
    return HistoryPoint(
      at: s.collectedAt,
      cpuPercent: s.cpu.utilizationPercent.valueOrNull,
      memoryPercent: total != null && used != null && total > 0
          ? used * 100 / total
          : null,
      diskPercent: disk,
      rxBytesPerSecond: rx,
      txBytesPerSecond: tx,
    );
  }

  final DateTime at;
  final double? cpuPercent;
  final double? memoryPercent;
  final double? diskPercent;
  final double? rxBytesPerSecond;
  final double? txBytesPerSecond;
}

/// Averages points into at most [maxPoints] buckets of equal duration, so a
/// day of one-minute samples fits a phone chart. Null values are skipped
/// within a bucket; a bucket with no value for a series stays null.
List<HistoryPoint> downsample(List<HistoryPoint> points, int maxPoints) {
  if (points.length <= maxPoints || maxPoints < 1) return points;
  final size = (points.length / maxPoints).ceil();
  double? avg(Iterable<double?> xs) {
    final v = xs.whereType<double>().toList();
    return v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;
  }

  return [
    for (var i = 0; i < points.length; i += size)
      () {
        final b = points.sublist(
          i,
          i + size > points.length ? points.length : i + size,
        );
        return HistoryPoint(
          at: b.last.at,
          cpuPercent: avg(b.map((p) => p.cpuPercent)),
          memoryPercent: avg(b.map((p) => p.memoryPercent)),
          diskPercent: avg(b.map((p) => p.diskPercent)),
          rxBytesPerSecond: avg(b.map((p) => p.rxBytesPerSecond)),
          txBytesPerSecond: avg(b.map((p) => p.txBytesPerSecond)),
        );
      }(),
  ];
}

/// History returned by `GET /v1/history`, stored column by column to keep
/// the response small.
class HostHistory {
  const HostHistory({required this.stepSeconds, required this.points});

  /// Seconds between points after downsampling.
  final int stepSeconds;
  final List<HistoryPoint> points;

  Map<String, Object?> toJson() {
    List<double?> col(double? Function(HistoryPoint) f) => [
      for (final p in points)
        if (f(p) case final v?) double.parse(v.toStringAsFixed(2)) else null,
    ];
    return {
      'step': stepSeconds,
      't': [for (final p in points) p.at.millisecondsSinceEpoch ~/ 1000],
      'cpu': col((p) => p.cpuPercent),
      'mem': col((p) => p.memoryPercent),
      'disk': col((p) => p.diskPercent),
      'rx': col((p) => p.rxBytesPerSecond),
      'tx': col((p) => p.txBytesPerSecond),
    };
  }

  /// Parses untrusted JSON. Columns that are missing or of the wrong length
  /// read as null.
  static HostHistory? fromJson(Object? json) {
    if (json is! Map) return null;
    final t = json['t'];
    if (t is! List) return null;
    final times = [for (final x in t) asInt(x)];
    if (times.contains(null)) return null;
    double? at(String key, int i) {
      final c = json[key];
      if (c is! List || c.length != times.length) return null;
      return asDouble(c[i]);
    }

    return HostHistory(
      stepSeconds: asInt(json['step']) ?? 60,
      points: [
        for (var i = 0; i < times.length; i++)
          HistoryPoint(
            at: DateTime.fromMillisecondsSinceEpoch(
              times[i]! * 1000,
              isUtc: true,
            ),
            cpuPercent: at('cpu', i),
            memoryPercent: at('mem', i),
            diskPercent: at('disk', i),
            rxBytesPerSecond: at('rx', i),
            txBytesPerSecond: at('tx', i),
          ),
      ],
    );
  }
}

/// Keeps one point per [interval] for [capacity] points (a day of minutes
/// by default), dropping the oldest. In memory only: history restarts with
/// the agent.
class HistoryBuffer {
  HistoryBuffer({
    this.capacity = 1440,
    this.interval = const Duration(minutes: 1),
  });

  final int capacity;
  final Duration interval;
  final _points = <HistoryPoint>[];

  List<HistoryPoint> get points => List.unmodifiable(_points);

  /// Adds [point] unless the previous point is less than [interval] old.
  void add(HistoryPoint point) {
    if (_points.isNotEmpty &&
        point.at.difference(_points.last.at) < interval * 0.9) {
      return;
    }
    _points.add(point);
    if (_points.length > capacity) _points.removeAt(0);
  }

  /// Points from the last [window] before [now], at most [maxPoints].
  HostHistory query(Duration window, DateTime now, {int maxPoints = 360}) {
    final from = now.subtract(window);
    final recent = _points.where((p) => !p.at.isBefore(from)).toList();
    final sampled = downsample(recent, maxPoints);
    final factor = sampled.isEmpty
        ? 1
        : (recent.length / sampled.length).ceil();
    return HostHistory(
      stepSeconds: interval.inSeconds * factor,
      points: sampled,
    );
  }
}
