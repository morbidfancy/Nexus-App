import '../core/diagnostics/trace.dart';
import '../core/health/health_result.dart';
import 'net_classify.dart';
import 'service_instance.dart';
import 'url_resolver.dart';

enum Verdict { ok, warning, problem }

/// Likely cause and suggested fixes for one address. Suggestions are text
/// only: nothing is ever changed automatically.
class Finding {
  const Finding(
    this.verdict,
    this.title,
    this.detail, [
    this.suggestions = const [],
  ]);
  final Verdict verdict;
  final String title;
  final String detail;
  final List<String> suggestions;
}

/// Where an address came from, for choosing advice.
class TraceContext {
  const TraceContext({
    required this.source,
    required this.vpnActive,
    this.kind,
    this.isAgent = false,
    this.hasTraefikTailscaleAddress = false,
  });
  final UrlSource source;
  final bool vpnActive;

  /// Network kind for private endpoints and "Traefik over …".
  final NetworkKind? kind;
  final bool isAgent;
  final bool hasTraefikTailscaleAddress;
}

const _unbraidTailscale =
    'Android runs one VPN app at a time. While unbraid is on, the Tailscale '
    'app is stopped, so Tailscale must be enabled inside unbraid.';

String _routeViaTip(TraceContext c) => c.hasTraefikTailscaleAddress
    ? 'Use a profile that lists "Traefik over Tailscale" (Remote does).'
    : 'Set Traefik’s Tailscale address in Settings → Reach Traefik over '
          'private networks, then use the Remote profile ("Traefik over '
          'Tailscale").';

Finding diagnose(EndpointTrace t, TraceContext c) {
  final dns = t.dns;
  final kinds = dns.kinds;
  final http = t.http;

  // Working.
  switch (http) {
    case Verified():
      return const Finding(
        Verdict.ok,
        'Works',
        'The service answered as expected.',
      );
    case NeedsSignIn():
      return Finding(
        Verdict.warning,
        'Reachable, behind Authentik',
        'The address answers with an Authentik sign-in. Opening it in the '
            'browser works after signing in; API status needs another path.',
        [
          if (!c.isAgent)
            'For integrations, add a private endpoint or ${_routeViaTip(c)}',
        ],
      );
    case Reachable(:final detail):
      return Finding(Verdict.ok, 'Reachable', detail);
    case _:
      break;
  }

  // Name lookup failed.
  if (dns.error != null) {
    if (dns.host.endsWith('.ts.net')) {
      return Finding(
        Verdict.problem,
        'Tailscale name not found',
        '${dns.host} is a MagicDNS name, which only resolves while Tailscale '
            'is connected.',
        [
          _unbraidTailscale,
          'Or use the Tailscale IP address (100.x.y.z) instead.',
        ],
      );
    }
    return Finding(
      Verdict.problem,
      'Name does not resolve',
      '${dns.host}: ${dns.error}.',
      [
        if (c.vpnActive)
          'A VPN is active. VPN apps such as unbraid resolve names on the exit '
              'the app uses (for example Proton), where home-only (split DNS) '
              'names do not exist. ${_routeViaTip(c)}',
        'Check the DNS record for this name with your DNS provider.',
      ],
    );
  }

  final tcp = t.tcp;
  final fake = kinds.contains(AddressKind.fakeIp);
  final tailscale = kinds.contains(AddressKind.tailscale);
  final private = kinds.contains(AddressKind.private);

  // Connection failed.
  if (tcp != null && !tcp.ok) {
    if (fake) {
      return Finding(
        Verdict.problem,
        'Sent through a VPN exit that cannot reach Nexus',
        'A VPN app answered ${dns.host} with a stand-in address '
            '(${dns.addresses.first.address}); unbraid and other sing-box '
            'apps do this and look the name up again on the exit Nexus Pulse '
            'uses there, for example Proton VPN. That exit could not connect '
            '(${tcp.error}).',
        [
          _routeViaTip(c),
          'Or in unbraid, give your Nexus domain a website route through '
              'Tailscale, and make sure it resolves to a home or tailnet '
              'address there.',
          'Or in unbraid, route Nexus Pulse itself through Tailscale (home).',
        ],
      );
    }
    if (tailscale || c.kind == NetworkKind.tailscale) {
      return Finding(
        Verdict.problem,
        tcp.refused
            ? 'Tailscale works, nothing listens on port ${tcp.port}'
            : 'No route over Tailscale',
        tcp.refused
            ? '${tcp.address} answered but refused port ${tcp.port}.'
            : 'Could not reach ${tcp.address}:${tcp.port} (${tcp.error}).',
        tcp.refused
            ? [
                if (c.source == UrlSource.routeVia)
                  'Traefik must listen on the Tailscale interface. If it binds '
                      'only a LAN address, enter that LAN address and reach it '
                      'through a Tailscale subnet route.'
                else
                  'The service must listen on the Tailscale interface or a '
                      'published port on all interfaces.',
              ]
            : [
                _unbraidTailscale,
                'Check that the host is online in the Tailscale admin console '
                    'and that ACLs allow this phone.',
              ],
      );
    }
    if (private) {
      return Finding(
        Verdict.problem,
        'Home network address not reachable',
        'Could not reach ${tcp.address}:${tcp.port} (${tcp.error}). Private '
            'addresses only work on the home network.',
        [
          if (c.vpnActive)
            'unbraid sends local-network addresses to the network the phone '
                'is on now. Away from home, advertise your home subnet from a '
                'Tailscale subnet router, or use Tailscale addresses.',
          'Away from home, use the Remote profile.',
        ],
      );
    }
    return Finding(
      Verdict.problem,
      'Public address not reachable',
      'Could not reach ${tcp.address}:${tcp.port} (${tcp.error}).',
      [
        'If Traefik is not meant to be public, reach it over Tailscale: '
            '${_routeViaTip(c)}',
        'If it is meant to be public, check the router’s port forwarding.',
      ],
    );
  }

  // Connected, but HTTP failed.
  if (http case Unavailable(:final reason)) {
    if (reason.contains('TLS')) {
      return Finding(
        Verdict.problem,
        'TLS failed',
        'Connected, but the certificate did not match ${dns.isIp ? 'the address' : dns.host} '
            'or could not be verified ($reason).',
        [
          if (c.source == UrlSource.routeVia)
            'Traefik answered on its private address but did not present a '
                'certificate for this domain. Check that Traefik serves the '
                'domain’s certificate on that entrypoint.'
          else
            'Check the certificate covers this name.',
        ],
      );
    }
    return Finding(Verdict.problem, 'Connected, but no usable answer', reason, [
      'Check the service is running and its path is right.',
    ]);
  }
  return const Finding(Verdict.warning, 'Not checked', 'No result.');
}

/// Findings about the phone's situation, independent of any service.
List<Finding> environmentFindings({
  required List<String> vpnInterfaces,
  required bool profileAllowsPublicRoute,
  required String profileName,
  required bool hasTraefikTailscaleAddress,
}) {
  if (vpnInterfaces.isEmpty) {
    return const [
      Finding(
        Verdict.ok,
        'No VPN detected',
        'Connections use the phone’s normal network.',
      ),
    ];
  }
  return [
    Finding(
      Verdict.warning,
      'A VPN is active (${vpnInterfaces.join(', ')})',
      'All connections from Nexus Pulse go through the VPN app, for example '
          'unbraid. $_unbraidTailscale',
      [
        if (profileAllowsPublicRoute)
          'The $profileName profile may use public Traefik routes, which go '
              'out through the VPN exit. The Remote profile uses only private '
              'paths.',
        if (!hasTraefikTailscaleAddress)
          'Set Traefik’s Tailscale address so services are reached through '
              'Tailscale regardless of DNS.',
      ],
    ),
  ];
}
