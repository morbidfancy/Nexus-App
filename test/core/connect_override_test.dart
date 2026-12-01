import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/net/connect_override.dart';
import 'package:nexus_pulse/core/net/home_probe.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';

/// A throwaway self-signed certificate for jellyfin.example.com, generated
/// per run so no private key is ever committed.
late String certDir;

void main() {
  setUpAll(() async {
    certDir = (await Directory.systemTemp.createTemp('np-cert')).path;
    final r = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      '$certDir/key.pem',
      '-out',
      '$certDir/cert.pem',
      '-days',
      '1',
      '-subj',
      '/CN=jellyfin.example.com',
      '-addext',
      'subjectAltName=DNS:jellyfin.example.com',
    ]);
    if (r.exitCode != 0) fail('openssl failed: ${r.stderr}');
  });

  test('plain http: connects to the override, keeps the Host header', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final hosts = <String?>[];
    server.listen((r) {
      hosts.add(r.headers.host);
      r.response
        ..write('ok')
        ..close();
    });
    final client = ReadOnlyClient(
      clientConnectingTo('127.0.0.1:${server.port}'),
    );
    final res = await client.get(Uri.parse('http://radarr.example.com/api'));
    expect(res.body, 'ok');
    expect(hosts.single, 'radarr.example.com');
  });

  test('https: TLS name and certificate check use the URL host', () async {
    final serverCtx = SecurityContext()
      ..useCertificateChain('$certDir/cert.pem')
      ..usePrivateKey('$certDir/key.pem');
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      serverCtx,
    );
    addTearDown(server.close);
    final seen = <String?>[];
    server.listen(
      (r) {
        seen.add(r.headers.host);
        r.response
          ..write('secure ok')
          ..close();
      },
      // The wrong-host request below is meant to fail its handshake.
      onError: (Object _) {},
    );
    final clientCtx = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificates('$certDir/cert.pem');

    // The domain never resolves; the connection goes to 127.0.0.1.
    final client = ReadOnlyClient(
      clientConnectingTo('127.0.0.1:${server.port}', context: clientCtx),
    );
    final res = await client.get(
      Uri.parse('https://jellyfin.example.com/System/Info/Public'),
    );
    expect(res.body, 'secure ok');
    expect(seen.single, startsWith('jellyfin.example.com'));

    // A different host name fails certificate verification: no silent trust.
    final wrong = ReadOnlyClient(
      clientConnectingTo('127.0.0.1:${server.port}', context: clientCtx),
    );
    await expectLater(
      wrong.get(Uri.parse('https://radarr.example.com/')),
      throwsA(anything),
    );
  });

  test('home check: valid certificate for the service name only', () async {
    final serverCtx = SecurityContext()
      ..useCertificateChain('$certDir/cert.pem')
      ..usePrivateKey('$certDir/key.pem');
    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      serverCtx,
    );
    addTearDown(server.close);
    server.listen((s) => s.destroy(), onError: (Object _) {});
    final clientCtx = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificates('$certDir/cert.pem');
    Future<bool> check(String name) => traefikAnswers(
      '127.0.0.1:${server.port}',
      defaultPort: 443,
      tlsHost: name,
      context: clientCtx,
    );
    expect(await check('jellyfin.example.com'), isTrue);
    expect(await check('other.example.org'), isFalse);
  });
}
