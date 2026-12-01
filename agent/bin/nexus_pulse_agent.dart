import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nexus_pulse_agent/agent.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

Future<void> main() async {
  final AgentConfig config;
  try {
    config = await AgentConfig.fromEnvironment(
      Platform.environment,
      readFile: readFileOrNull,
    );
  } on ConfigError catch (e) {
    stderr.writeln(e);
    exitCode = 2;
    return;
  }

  // Containers are collected on their own, slower schedule.
  Metric<List<ContainerInfo>> containers = const NotAvailable(
    'First container collection not finished',
  );
  Timer? containerTimer;
  final dockerApi = config.dockerApi;
  if (dockerApi != null) {
    final containerCollector = ContainerCollector(httpDockerGet(dockerApi));
    var busy = false;
    Future<void> collectContainers() async {
      if (busy) return;
      busy = true;
      try {
        containers = await containerCollector.collect();
      } finally {
        busy = false;
      }
    }

    unawaited(collectContainers());
    containerTimer = Timer.periodic(
      config.containerInterval,
      (_) => unawaited(collectContainers()),
    );
  }

  final collector = Collector(
    containers: dockerApi == null ? null : () => containers,
    paths: config.paths,
    interval: config.interval,
    includeMounts: config.includeMounts,
    excludeInterfaces: config.excludeInterfaces,
  );
  HostSnapshot? latest;
  var collecting = false;
  Future<void> tick() async {
    if (collecting) return;
    collecting = true;
    try {
      latest = await collector.collect();
    } catch (e) {
      stderr.writeln('Collection failed: ${e.runtimeType}');
    } finally {
      collecting = false;
    }
  }

  // Collect on a fixed interval and serve the cached result, so request rate
  // never drives collection load.
  await tick();
  final timer = Timer.periodic(config.interval, (_) => unawaited(tick()));

  final handler = AgentHandler(token: config.token, latest: () => latest);
  final server = await HttpServer.bind(config.bindAddress, config.port)
    ..autoCompress = true
    ..serverHeader = null
    ..idleTimeout = const Duration(seconds: 30);
  stdout.writeln('nexus-pulse-agent $agentVersion listening; $config');

  ProcessSignal.sigterm.watch().listen((_) async {
    timer.cancel();
    containerTimer?.cancel();
    await server.close();
    exit(0);
  });

  await for (final request in server) {
    final response = handler.handle(
      method: request.method,
      path: request.uri.path,
      authorization: request.headers.value(HttpHeaders.authorizationHeader),
      clientAddress: request.connectionInfo?.remoteAddress.address ?? '?',
    );
    // Log method, path and status only; never headers or tokens.
    stdout.writeln('${request.method} ${request.uri.path} ${response.status}');
    request.response.statusCode = response.status;
    response.headers.forEach(request.response.headers.set);
    request.response.headers.contentType = ContentType.json;
    if (request.method.toUpperCase() != 'HEAD' && response.body != null) {
      request.response.write(jsonEncode(response.body));
    }
    await request.response.close();
  }
}
