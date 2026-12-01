import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/diagnostics/trace.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/domain/diagnosis.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';

EndpointTrace trace(
  String host,
  List<String> ips, {
  bool? tcpOk,
  String tcpError = 'Timed out',
  HealthResult? http,
  String? dnsError,
}) {
  final dns = DnsStep(
    host: host,
    isIp: InternetAddress.tryParse(host) != null,
    addresses: [for (final ip in ips) InternetAddress(ip)],
    error: dnsError,
  );
  if (dnsError != null || tcpOk == null) {
    return EndpointTrace(dns: dns, http: http);
  }
  return EndpointTrace(
    dns: dns,
    tcp: TcpStep(
      address: ips.first,
      port: 443,
      ok: tcpOk,
      error: tcpOk ? null : tcpError,
    ),
    http: http,
  );
}

const route = TraceContext(source: UrlSource.generated, vpnActive: true);

String all(Finding f) => '${f.title} ${f.detail} ${f.suggestions.join(' ')}';

void main() {
  test('working', () {
    final f = diagnose(
      trace(
        'jellyfin.example.com',
        ['203.0.113.7'],
        tcpOk: true,
        http: const Verified(latency: Duration.zero),
      ),
      route,
    );
    expect(f.verdict, Verdict.ok);
  });

  test(
    'unbraid + Proton: stand-in address and the exit cannot reach Nexus',
    () {
      final f = diagnose(
        trace('jellyfin.example.com', ['198.18.0.12'], tcpOk: false),
        route,
      );
      expect(f.verdict, Verdict.problem);
      expect(f.title, 'Sent through a VPN exit that cannot reach Nexus');
      expect(all(f), contains('Proton'));
      expect(all(f), contains('Set Traefik’s Tailscale address'));
      final withAddress = diagnose(
        trace('jellyfin.example.com', ['198.18.0.12'], tcpOk: false),
        const TraceContext(
          source: UrlSource.generated,
          vpnActive: true,
          hasTraefikTailscaleAddress: true,
        ),
      );
      expect(all(withAddress), contains('Traefik over Tailscale'));
      expect(
        all(withAddress),
        isNot(contains('Set Traefik’s Tailscale address')),
      );
    },
  );

  test('MagicDNS name not resolved points at Tailscale inside unbraid', () {
    final f = diagnose(
      trace('nexus.tailnet.ts.net', [], dnsError: 'Failed host lookup'),
      route,
    );
    expect(f.title, 'Tailscale name not found');
    expect(all(f), contains('Tailscale must be enabled inside unbraid'));
  });

  test('split-DNS name under a VPN', () {
    final f = diagnose(
      trace('jellyfin.example.com', [], dnsError: 'No address'),
      route,
    );
    expect(all(f), contains('resolve names on the exit'));
  });

  test('Tailscale timeout vs refused', () {
    const ctx = TraceContext(
      source: UrlSource.routeVia,
      vpnActive: true,
      kind: NetworkKind.tailscale,
    );
    final timeout = diagnose(
      trace('100.64.0.5', ['100.64.0.5'], tcpOk: false),
      ctx,
    );
    expect(timeout.title, 'No route over Tailscale');
    expect(all(timeout), contains('inside unbraid'));
    final refused = diagnose(
      trace(
        '100.64.0.5',
        ['100.64.0.5'],
        tcpOk: false,
        tcpError: 'Connection refused',
      ),
      ctx,
    );
    expect(refused.title, contains('nothing listens on port 443'));
    expect(
      all(refused),
      contains('Traefik must listen on the Tailscale interface'),
    );
  });

  test('LAN address away from home with unbraid', () {
    final f = diagnose(
      trace('192.168.1.5', ['192.168.1.5'], tcpOk: false),
      const TraceContext(
        source: UrlSource.private,
        vpnActive: true,
        kind: NetworkKind.lan,
      ),
    );
    expect(f.title, 'Home network address not reachable');
    expect(all(f), contains('subnet router'));
  });

  test('certificate mismatch over Traefik on Tailscale', () {
    final f = diagnose(
      trace(
        '100.64.0.5',
        ['100.64.0.5'],
        tcpOk: true,
        http: const Unavailable(
          'TLS handshake failed (certificate or HTTPS setup)',
        ),
      ),
      const TraceContext(
        source: UrlSource.routeVia,
        vpnActive: false,
        kind: NetworkKind.tailscale,
      ),
    );
    expect(f.title, 'TLS failed');
    expect(all(f), contains('certificate for this domain'));
  });

  test('environment findings', () {
    expect(
      environmentFindings(
        vpnInterfaces: const [],
        profileAllowsPublicRoute: true,
        profileName: 'Home',
        hasTraefikTailscaleAddress: false,
      ).single.verdict,
      Verdict.ok,
    );
    final f = environmentFindings(
      vpnInterfaces: const ['tun0'],
      profileAllowsPublicRoute: true,
      profileName: 'Home',
      hasTraefikTailscaleAddress: false,
    ).single;
    expect(f.verdict, Verdict.warning);
    expect(all(f), contains('Remote profile'));
    expect(all(f), contains('Tailscale address'));
  });
}
