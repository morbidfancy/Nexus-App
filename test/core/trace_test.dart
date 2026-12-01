import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexus_pulse/core/diagnostics/trace.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/core/health/probe.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';

void main() {
  test('traces DNS, TCP and HTTP against a real local server', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen(
      (r) => r.response
        ..headers.contentType = ContentType.json
        ..write('{"version":"1"}')
        ..close(),
    );
    final t = await traceEndpoint(
      uri: Uri.parse('http://127.0.0.1:${server.port}'),
      connectTo: null,
      client: ReadOnlyClient(http.Client()),
      spec: const ProbeSpec(
        path: '/x',
        expectJson: true,
        versionField: 'version',
      ),
    );
    expect(t.dns.isIp, isTrue);
    expect(t.tcp!.ok, isTrue);
    expect(t.http, isA<Verified>());
  });

  test(
    'a closed port is reported as refused, without an HTTP attempt',
    () async {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = s.port;
      await s.close();
      final t = await traceEndpoint(
        uri: Uri.parse('http://127.0.0.1:$port'),
        connectTo: null,
        client: ReadOnlyClient(http.Client()),
        spec: const ProbeSpec(),
      );
      expect(t.tcp!.ok, isFalse);
      expect(t.tcp!.refused, isTrue);
      expect(t.http, isNull);
    },
  );

  test('connectTo is what gets looked up and connected', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((r) => r.response..close());
    final t = await traceEndpoint(
      uri: Uri.parse('http://never-resolves.invalid/'),
      connectTo: '127.0.0.1:${server.port}',
      client: ReadOnlyClient(http.Client()),
      spec: const ProbeSpec(),
    );
    expect(t.dns.host, '127.0.0.1');
    expect(t.tcp!.ok, isTrue);
  });
}
