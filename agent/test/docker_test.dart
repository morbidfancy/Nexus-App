import 'dart:convert';
import 'dart:io';

import 'package:nexus_pulse_agent/agent.dart';
import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

final listJson = [
  {
    'Id': 'aaa111',
    'Names': ['/jellyfin'],
    'Image': 'jellyfin/jellyfin:10',
    'State': 'running',
    'Status': 'Up 3 hours (healthy)',
    'Labels': {
      'com.docker.compose.project': 'media',
      'traefik.http.routers.jellyfin.rule': 'Host(`jellyfin.example.com`)',
      'com.example.password': 'hunter2',
    },
  },
  {
    'Id': 'bbb222',
    'Names': ['/radarr'],
    'Image': 'radarr',
    'State': 'running',
    'Status': 'Up 5 minutes (unhealthy)',
    'Labels': <String, String>{},
  },
  {
    'Id': 'ccc333',
    'Names': ['/old-job'],
    'Image': 'job',
    'State': 'exited',
    'Status': 'Exited (1) 2 days ago',
  },
  {'garbage': true},
];

Map<String, Object?> stats(
  int container,
  int system, {
  int usage = 200 * 1024 * 1024,
}) => {
  'cpu_stats': {
    'cpu_usage': {'total_usage': container},
    'system_cpu_usage': system,
    'online_cpus': 4,
  },
  'memory_stats': {
    'usage': usage,
    'limit': 1024 * 1024 * 1024,
    'stats': {'inactive_file': 50 * 1024 * 1024},
  },
};

void main() {
  test('parses the container list', () {
    final l = parseContainerList(listJson);
    expect(l.map((c) => c.name), ['jellyfin', 'old-job', 'radarr']);
    expect(l.first.composeProject, 'media');
    expect(l.first.routeHosts, ['jellyfin.example.com']);
    expect(l.last.routeHosts, isEmpty);
    expect(parseContainerList('x'), isEmpty);
  });

  test('health from status text', () {
    expect(parseHealth('Up 3 hours (healthy)').valueOrNull, 'healthy');
    expect(
      parseHealth('Up 1 minute (health: starting)').valueOrNull,
      'starting',
    );
    expect(parseHealth('Up 2 days'), isA<Unsupported<String>>());
  });

  test('cpu percent and memory like docker stats', () {
    final a = parseCpuSample(stats(1000, 100000))!;
    final b = parseCpuSample(stats(3000, 200000))!;
    expect(containerCpuPercent(a, b), 8.0); // 2000/100000 * 4 cores * 100
    expect(containerCpuPercent(b, a), isNull);
    final m = parseMemory(stats(0, 0))!;
    expect(m.used, 150 * 1024 * 1024);
    expect(m.limit, 1024 * 1024 * 1024);
    expect(parseMemory('x'), isNull);
  });

  test('collector: only list and stats, warming up then measured', () async {
    final requested = <String>[];
    var round = 0;
    Future<Object?> fake(String path) async {
      requested.add(path);
      if (path == '/containers/json?all=1') return listJson;
      final base = round == 0 ? 1000 : 3000;
      return stats(base, round == 0 ? 100000 : 200000);
    }

    final c = ContainerCollector(fake);
    final first = (await c.collect()).valueOrNull!;
    expect(
      first.firstWhere((x) => x.name == 'jellyfin').cpuPercent,
      isA<NotAvailable<double>>(),
    );
    round = 1;
    final second = (await c.collect()).valueOrNull!;
    final jf = second.firstWhere((x) => x.name == 'jellyfin');
    expect(jf.cpuPercent.valueOrNull, 8.0);
    expect(jf.memoryBytes.valueOrNull, 150 * 1024 * 1024);
    expect(jf.health.valueOrNull, 'healthy');
    expect(jf.restartCount, isA<Unsupported<int>>());
    final old = second.firstWhere((x) => x.name == 'old-job');
    expect(old.cpuPercent, isA<Unsupported<double>>());
    // Stats are only requested for running containers, and nothing else.
    expect(requested.toSet(), {
      '/containers/json?all=1',
      '/containers/aaa111/stats?stream=false&one-shot=true',
      '/containers/bbb222/stats?stream=false&one-shot=true',
    });
    expect(ContainerCounts.of(second).unhealthy, 1);
  });

  test('an unreachable Docker API is reported, not hidden', () async {
    final c = ContainerCollector(
      (_) async => throw const SocketException('refused'),
    );
    expect(await c.collect(), isA<NotAvailable<List<ContainerInfo>>>());
  });

  test('httpDockerGet talks to a real HTTP endpoint with GET only', () async {
    final methods = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      methods.add('${r.method} ${r.uri}');
      r.response.headers.contentType = ContentType.json;
      r.response.write(
        jsonEncode(r.uri.path == '/containers/json' ? listJson : stats(1, 1)),
      );
      await r.response.close();
    });
    addTearDown(server.close);
    final get = httpDockerGet(Uri.parse('http://127.0.0.1:${server.port}'));
    final result = await ContainerCollector(get).collect();
    expect(result.valueOrNull!.length, 3);
    expect(methods.every((m) => m.startsWith('GET ')), isTrue);
    // Route hosts are served; other labels never leave the host.
    final served = jsonEncode([
      for (final c in result.valueOrNull!) c.toJson(),
    ]);
    expect(served, contains('jellyfin.example.com'));
    expect(served, isNot(contains('hunter2')));
  });

  group('config', () {
    final token = 'a' * 40;
    Future<AgentConfig> cfg(Map<String, String> env) =>
        AgentConfig.fromEnvironment({
          'NEXUS_AGENT_TOKEN': token,
          ...env,
        }, readFile: (_) async => null);

    test('container monitoring is off unless configured', () async {
      expect((await cfg({})).dockerApi, isNull);
    });

    test('accepts an http proxy and refuses a unix socket', () async {
      expect(
        (await cfg({'NEXUS_AGENT_DOCKER_API': 'http://127.0.0.1:2377'}))
            .dockerApi!
            .port,
        2377,
      );
      await expectLater(
        cfg({'NEXUS_AGENT_DOCKER_API': 'unix:///var/run/docker.sock'}),
        throwsA(isA<ConfigError>()),
      );
      await expectLater(
        cfg({
          'NEXUS_AGENT_DOCKER_API': 'http://127.0.0.1:2377',
          'NEXUS_AGENT_CONTAINER_INTERVAL_SECONDS': '5',
        }),
        throwsA(isA<ConfigError>()),
      );
    });
  });

  test(
    'snapshot carries containers when the collector provides them',
    () async {
      final collector = Collector(
        paths: const CollectorPaths(),
        interval: const Duration(seconds: 10),
        readFile: (_) async => null,
        df: (_) async => '',
        containers: () => const Measured([]),
      );
      expect(
        (await collector.collect()).containers,
        isA<Measured<List<ContainerInfo>>>(),
      );
      final off = Collector(
        paths: const CollectorPaths(),
        interval: const Duration(seconds: 10),
        readFile: (_) async => null,
        df: (_) async => '',
      );
      expect(
        (await off.collect()).containers,
        isA<Unsupported<List<ContainerInfo>>>(),
      );
    },
  );
}
