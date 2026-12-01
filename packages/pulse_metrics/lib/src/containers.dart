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
    this.routeHosts = const [],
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

  /// Host names from the container's Traefik router rules, for service
  /// discovery. Only `Host(...)` names are taken from the labels.
  final List<String> routeHosts;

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
    if (routeHosts.isNotEmpty) 'routeHosts': routeHosts,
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
      routeHosts: [
        if (json['routeHosts'] case final List<Object?> hosts)
          for (final h in hosts)
            if (h is String && isRouteHost(h)) h,
      ],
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

// Matches Host(...) only; HostRegexp(...) and HostSNI(...) do not match.
final _hostCall = RegExp(r'\bHost\(([^)]*)\)');
final _quoted = RegExp(r'`([^`]*)`|"([^"]*)"');
final _hostName = RegExp(
  r'^(?=.{1,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$',
);

/// Whether [value] is a plain DNS host name (no wildcard, port or path).
bool isRouteHost(String value) => _hostName.hasMatch(value);

/// Host names in the `traefik.http.routers.*.rule` labels of a container.
///
/// Containers with `traefik.enable=false` have none. `HostRegexp` and
/// `HostSNI` rules are ignored. Every other label is ignored.
List<String> traefikHostsFromLabels(Map<Object?, Object?> labels) {
  if (labels['traefik.enable'] == 'false') return const [];
  final hosts = <String>{};
  for (final e in labels.entries) {
    final key = e.key;
    final value = e.value;
    if (key is! String || value is! String) continue;
    if (!key.startsWith('traefik.http.routers.') || !key.endsWith('.rule')) {
      continue;
    }
    for (final call in _hostCall.allMatches(value)) {
      for (final q in _quoted.allMatches(call.group(1)!)) {
        final name = (q.group(1) ?? q.group(2)!).trim().toLowerCase();
        if (isRouteHost(name)) hosts.add(name);
      }
    }
  }
  return hosts.toList()..sort();
}
