import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pulse_metrics/pulse_metrics.dart';

/// Fetches a JSON document from the Docker API by path, or throws.
typedef DockerGet = Future<Object?> Function(String pathAndQuery);

/// GETs JSON from a Docker API endpoint reached over HTTP, such as a
/// restricted proxy. Only GET is ever sent.
DockerGet httpDockerGet(
  Uri base, {
  Duration timeout = const Duration(seconds: 5),
}) {
  final client = HttpClient()..connectionTimeout = timeout;
  return (pathAndQuery) async {
    final request = await client
        .getUrl(base.resolve(pathAndQuery))
        .timeout(timeout);
    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode != 200) {
      throw HttpException('Docker API returned HTTP ${response.statusCode}');
    }
    return jsonDecode(body);
  };
}

/// A container from `GET /containers/json`.
class ListedContainer {
  const ListedContainer({
    required this.id,
    required this.name,
    required this.image,
    required this.state,
    required this.status,
    required this.composeProject,
    this.routeHosts = const [],
  });
  final String id;
  final String name;
  final String image;
  final String state;
  final String status;
  final String? composeProject;

  /// Host names from Traefik router rules; no other label is kept.
  final List<String> routeHosts;
}

List<ListedContainer> parseContainerList(Object? json) {
  if (json is! List) return const [];
  final out = <ListedContainer>[];
  for (final c in json) {
    if (c is! Map) continue;
    final id = c['Id'];
    final names = c['Names'];
    final state = c['State'];
    if (id is! String || state is! String) continue;
    final rawName = names is List && names.isNotEmpty && names.first is String
        ? names.first as String
        : id.substring(0, id.length < 12 ? id.length : 12);
    final labels = c['Labels'];
    final project = labels is Map ? labels['com.docker.compose.project'] : null;
    out.add(
      ListedContainer(
        id: id,
        name: rawName.replaceFirst(RegExp('^/'), ''),
        image: c['Image'] is String ? c['Image'] as String : '',
        state: state,
        status: c['Status'] is String ? c['Status'] as String : '',
        composeProject: project is String ? project : null,
        routeHosts: labels is Map ? traefikHostsFromLabels(labels) : const [],
      ),
    );
  }
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

/// Health from Docker's status text, e.g. "Up 2 hours (healthy)".
Metric<String> parseHealth(String status) {
  final m = RegExp(r'\((healthy|unhealthy|health: starting)\)')
      .firstMatch(status);
  if (m == null) return const Unsupported('No health check defined');
  final value = m.group(1)!;
  return Measured(value == 'health: starting' ? 'starting' : value);
}

class CpuSample {
  const CpuSample(this.containerTotal, this.systemTotal, this.onlineCpus);
  final int containerTotal;
  final int systemTotal;
  final int onlineCpus;
}

/// CPU counters from a one-shot stats document.
CpuSample? parseCpuSample(Object? stats) {
  if (stats is! Map) return null;
  final cpu = stats['cpu_stats'];
  if (cpu is! Map) return null;
  final usage = cpu['cpu_usage'];
  final total = usage is Map ? usage['total_usage'] : null;
  final system = cpu['system_cpu_usage'];
  var online = cpu['online_cpus'];
  if (online is! int || online <= 0) {
    final percpu = usage is Map ? usage['percpu_usage'] : null;
    online = percpu is List && percpu.isNotEmpty ? percpu.length : 1;
  }
  if (total is! int || system is! int) return null;
  return CpuSample(total, system, online);
}

/// Docker's CPU percentage between two samples (100% = one full core).
double? containerCpuPercent(CpuSample previous, CpuSample current) {
  final dContainer = current.containerTotal - previous.containerTotal;
  final dSystem = current.systemTotal - previous.systemTotal;
  if (dSystem <= 0 || dContainer < 0) return null;
  return dContainer / dSystem * current.onlineCpus * 100;
}

/// Memory in use excluding page cache, as `docker stats` reports it.
({int used, int limit})? parseMemory(Object? stats) {
  if (stats is! Map) return null;
  final mem = stats['memory_stats'];
  if (mem is! Map) return null;
  final usage = mem['usage'];
  final limit = mem['limit'];
  if (usage is! int || limit is! int) return null;
  final detail = mem['stats'];
  var cache = 0;
  if (detail is Map) {
    final v2 = detail['inactive_file'];
    final v1 = detail['total_inactive_file'] ?? detail['cache'];
    cache = v2 is int ? v2 : (v1 is int ? v1 : 0);
  }
  final used = usage - cache;
  return (used: used < 0 ? usage : used, limit: limit);
}

/// Collects container state through the Docker API, using only
/// `GET /containers/json` and one-shot `GET /containers/{id}/stats`.
class ContainerCollector {
  ContainerCollector(this._get, {this.concurrency = 4});

  final DockerGet _get;
  final int concurrency;
  final _previousCpu = <String, CpuSample>{};

  static const _restartCount = Unsupported<int>(
    'Needs container inspect, which the metrics proxy does not allow',
  );

  Future<Metric<List<ContainerInfo>>> collect() async {
    final List<ListedContainer> listed;
    try {
      listed = parseContainerList(await _get('/containers/json?all=1'));
    } on Object catch (e) {
      return NotAvailable('Docker API not reachable (${e.runtimeType})');
    }

    final stats = <String, Object?>{};
    final running = listed.where((c) => c.state == 'running').toList();
    var next = 0;
    Future<void> worker() async {
      while (next < running.length) {
        final c = running[next++];
        try {
          stats[c.id] = await _get(
            '/containers/${c.id}/stats?stream=false&one-shot=true',
          );
        } on Object {
          stats[c.id] = null;
        }
      }
    }

    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
    _previousCpu.removeWhere((id, _) => !running.any((c) => c.id == id));

    return Measured([
      for (final c in listed) _info(c, c.state == 'running', stats[c.id]),
    ]);
  }

  ContainerInfo _info(ListedContainer c, bool running, Object? stats) {
    Metric<double> cpu;
    Metric<int> memory;
    Metric<int> limit;
    if (!running) {
      cpu = const Unsupported('Not running');
      memory = const Unsupported('Not running');
      limit = const Unsupported('Not running');
    } else {
      final sample = parseCpuSample(stats);
      final previous = _previousCpu[c.id];
      if (sample == null) {
        cpu = const NotAvailable('Stats not readable');
      } else {
        final pct = previous == null
            ? null
            : containerCpuPercent(previous, sample);
        cpu = previous == null
            ? const NotAvailable('Warming up: needs two samples')
            : (pct == null
                  ? const NotAvailable('Counters did not advance')
                  : Measured(pct));
        _previousCpu[c.id] = sample;
      }
      final mem = parseMemory(stats);
      memory = mem == null
          ? const NotAvailable('Stats not readable')
          : Measured(mem.used);
      limit = mem == null
          ? const NotAvailable('Stats not readable')
          : Measured(mem.limit);
    }
    return ContainerInfo(
      name: c.name,
      image: c.image,
      state: c.state,
      status: c.status,
      health: parseHealth(c.status),
      composeProject: c.composeProject,
      routeHosts: c.routeHosts,
      cpuPercent: cpu,
      memoryBytes: memory,
      memoryLimitBytes: limit,
      restartCount: _restartCount,
    );
  }
}
