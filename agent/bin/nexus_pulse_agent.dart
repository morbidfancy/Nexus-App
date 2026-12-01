import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nexus_pulse_agent/agent.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

const _usage = '''
nexus-pulse-agent [command]

Commands:
  serve                      Run the agent (default).
  pair --name NAME [--scopes metrics,containers,alerts] [--ttl-minutes 10] [--url URL]
                             Approve a new device: prints a single-use pairing
                             QR code. Requires NEXUS_AGENT_STATE_DIR.
  devices                    List paired devices.
  revoke DEVICE_ID           Revoke a paired device's token.
''';

Future<void> main(List<String> args) async {
  final command = args.isEmpty ? 'serve' : args.first;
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
  switch (command) {
    case 'serve':
      await _serve(config);
    case 'pair':
      await _pair(config, args.skip(1).toList());
    case 'devices':
      await _devices(config);
    case 'revoke':
      await _revoke(config, args.skip(1).toList());
    default:
      stdout.write(_usage);
      exitCode = command == 'help' || command == '--help' ? 0 : 64;
  }
}

Future<DeviceRegistry?> _registry(AgentConfig config) async {
  final dir = config.stateDir;
  if (dir == null) {
    stderr.writeln('Pairing needs NEXUS_AGENT_STATE_DIR.');
    exitCode = 2;
    return null;
  }
  return DeviceRegistry.open(dir);
}

String? _option(List<String> args, String name) {
  final i = args.indexOf('--$name');
  return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
}

Future<void> _pair(AgentConfig config, List<String> args) async {
  final registry = await _registry(config);
  if (registry == null) return;
  final name = _option(args, 'name')?.trim();
  if (name == null || name.isEmpty) {
    stderr.writeln('Give the device a name: pair --name "Phone"');
    exitCode = 64;
    return;
  }
  final scopes = Scope.parseList(_option(args, 'scopes') ?? 'metrics');
  if (!scopes.contains(Scope.metrics)) scopes.add(Scope.metrics);
  final ttl = int.tryParse(_option(args, 'ttl-minutes') ?? '10');
  if (ttl == null || ttl < 1 || ttl > 60) {
    stderr.writeln('--ttl-minutes must be 1-60');
    exitCode = 64;
    return;
  }
  final url = Uri.tryParse(_option(args, 'url') ?? '') ?? config.pairUrl!;
  final effectiveUrl = url.host.isEmpty ? config.pairUrl! : url;
  final now = DateTime.now().toUtc();
  final code = await registry.createEnrollment(
    deviceName: name,
    scopes: scopes,
    now: now,
    ttl: Duration(minutes: ttl),
  );
  final link = PairingLink(
    agentUrl: effectiveUrl,
    code: code,
    hostId: registry.hostId,
    hostName: Platform.localHostname,
    expiresAt: now.add(Duration(minutes: ttl)),
  );
  stdout
    ..writeln(qrText(link.toString()))
    ..writeln('Scan in Nexus Pulse: Settings → Monitoring → Pair with QR code.')
    ..writeln('Device: $name · scopes: ${scopes.map((s) => s.name).join(', ')}')
    ..writeln('Agent address: $effectiveUrl')
    ..writeln('Host fingerprint: ${shortFingerprint(registry.hostId)}')
    ..writeln(
      'Single use; expires in $ttl minutes (${link.expiresAt.toIso8601String()}).',
    )
    ..writeln()
    ..writeln('Or paste this link in the app:')
    ..writeln(link);
}

Future<void> _devices(AgentConfig config) async {
  final registry = await _registry(config);
  if (registry == null) return;
  stdout.writeln('Host fingerprint: ${shortFingerprint(registry.hostId)}');
  if (registry.devices.isEmpty) {
    stdout.writeln('No paired devices.');
    return;
  }
  for (final d in registry.devices) {
    stdout.writeln(
      '${d.id}  ${d.name}  [${d.scopes.map((s) => s.name).join(', ')}]  '
      'paired ${d.createdAt.toIso8601String()}',
    );
  }
}

Future<void> _revoke(AgentConfig config, List<String> args) async {
  final registry = await _registry(config);
  if (registry == null) return;
  if (args.isEmpty) {
    stderr.writeln('Usage: revoke DEVICE_ID');
    exitCode = 64;
    return;
  }
  final ok = await registry.revoke(args.first);
  stdout.writeln(ok ? 'Revoked ${args.first}.' : 'No device ${args.first}.');
  if (!ok) exitCode = 1;
}

Future<void> _serve(AgentConfig config) async {
  final registry = config.stateDir == null
      ? null
      : await DeviceRegistry.open(config.stateDir!);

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
  final alerts = AlertService(
    stateDir: config.stateDir,
    notify: config.ntfyUrl == null
        ? null
        : ntfyNotifier(config.ntfyUrl!, token: config.ntfyToken),
  );
  await alerts.load();
  HostSnapshot? latest;
  // A day of one-minute points, in memory only.
  final history = HistoryBuffer();
  var collecting = false;
  Future<void> tick() async {
    if (collecting) return;
    collecting = true;
    try {
      final snapshot = await collector.collect();
      latest = snapshot;
      history.add(HistoryPoint.fromSnapshot(snapshot));
      await alerts.onSnapshot(snapshot, DateTime.now().toUtc());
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

  final handler = AgentHandler(
    token: config.token,
    devices: registry,
    latest: () => latest,
    history: (window) => history.query(window, DateTime.now().toUtc()),
    alerts: alerts,
  );
  final server = await HttpServer.bind(config.bindAddress, config.port)
    ..autoCompress = true
    ..serverHeader = null
    ..idleTimeout = const Duration(seconds: 30);
  stdout.writeln('nexus-pulse-agent $agentVersion listening; $config');
  if (registry != null) {
    stdout.writeln('Host fingerprint: ${shortFingerprint(registry.hostId)}');
  }

  ProcessSignal.sigterm.watch().listen((_) async {
    timer.cancel();
    containerTimer?.cancel();
    await server.close();
    exit(0);
  });

  await for (final request in server) {
    String? body;
    if (const {'POST', 'PUT'}.contains(request.method.toUpperCase())) {
      body = await _readBody(request);
    }
    final response = await handler.handle(
      method: request.method,
      path: request.uri.path,
      authorization: request.headers.value(HttpHeaders.authorizationHeader),
      clientAddress: request.connectionInfo?.remoteAddress.address ?? '?',
      query: request.uri.queryParameters,
      body: body,
    );
    // Log method, path and status only; never headers, bodies or tokens.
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

/// Reads at most 4 KB of a request body.
Future<String?> _readBody(HttpRequest request) async {
  const limit = 4096;
  final bytes = <int>[];
  await for (final chunk in request) {
    bytes.addAll(chunk);
    if (bytes.length > limit) return null;
  }
  return utf8.decode(bytes, allowMalformed: true);
}
