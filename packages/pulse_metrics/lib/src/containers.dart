import 'metric.dart';

/// One container as reported by the agent. Built only from the Docker
/// container list and stats endpoints, never from container inspect (which
/// exposes environment variables).
class ContainerInfo {
  const ContainerInfo({
    required this.name,
    required this.image,
    required this.state,
    required this.status,
    required this.health,
    required this.composeProject,
    required this.cpuPercent,
    required this.memoryBytes,
    required this.memoryLimitBytes,
    required this.restartCount,
  });

  final String name;
  final String image;

  /// Docker state: running, exited, paused, restarting, created, removing, dead.
  final String state;

  /// Docker's own status text, for example "Up 3 hours (healthy)".
  final String status;

  /// healthy, unhealthy or starting; [Unsupported] when the container has no
  /// health check.
  final Metric<String> health;

  /// `com.docker.compose.project` label, when present.
  final String? composeProject;
  final Metric<double> cpuPercent;
  final Metric<int> memoryBytes;
  final Metric<int> memoryLimitBytes;
  final Metric<int> restartCount;

  bool get isRunning => state == 'running';
  bool get isStopped =>
      state == 'exited' || state == 'dead' || state == 'created';
  bool get isUnhealthy => health.valueOrNull == 'unhealthy';
  bool get isRestarting => state == 'restarting';

  Map<String, Object?> toJson() => {
    'name': name,
    'image': image,
    'state': state,
    'status': status,
    'health': health.toJson((v) => v),
    if (composeProject != null) 'composeProject': composeProject,
    'cpuPercent': cpuPercent.toJson((v) => v),
    'memoryBytes': memoryBytes.toJson((v) => v),
    'memoryLimitBytes': memoryLimitBytes.toJson((v) => v),
    'restartCount': restartCount.toJson((v) => v),
  };

  static ContainerInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = asString(json['name']);
    final state = asString(json['state']);
    if (name == null || name.isEmpty || state == null) return null;
    return ContainerInfo(
      name: name,
      image: asString(json['image']) ?? '',
      state: state,
      status: asString(json['status']) ?? '',
      health: Metric.fromJson(json['health'], asString),
      composeProject: asString(json['composeProject']),
      cpuPercent: Metric.fromJson(json['cpuPercent'], asDouble),
      memoryBytes: Metric.fromJson(json['memoryBytes'], asInt),
      memoryLimitBytes: Metric.fromJson(json['memoryLimitBytes'], asInt),
      restartCount: Metric.fromJson(json['restartCount'], asInt),
    );
  }
}

/// Counts derived from a container list.
class ContainerCounts {
  const ContainerCounts({
    required this.total,
    required this.running,
    required this.stopped,
    required this.unhealthy,
    required this.restarting,
  });

  factory ContainerCounts.of(List<ContainerInfo> containers) => ContainerCounts(
    total: containers.length,
    running: containers.where((c) => c.isRunning).length,
    stopped: containers.where((c) => c.isStopped).length,
    unhealthy: containers.where((c) => c.isUnhealthy).length,
    restarting: containers.where((c) => c.isRestarting).length,
  );

  final int total;
  final int running;
  final int stopped;
  final int unhealthy;
  final int restarting;
}
