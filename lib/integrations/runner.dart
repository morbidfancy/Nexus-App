import 'package:http/http.dart' as http;

import '../core/health/health_result.dart';
import '../core/health/probe.dart';
import '../core/net/connect_override.dart';
import '../core/net/read_only_client.dart';
import '../domain/freshness.dart';
import '../domain/integration.dart';
import '../domain/service_instance.dart';
import '../domain/url_resolver.dart';
import '../domain/url_settings.dart';
import 'adapter.dart';

/// Order in which private endpoints are tried for API access.
const _privateOrder = [
  NetworkKind.tailscale,
  NetworkKind.lan,
  NetworkKind.wireguard,
  NetworkKind.pangolin,
  NetworkKind.twingate,
  NetworkKind.customHttps,
];

/// Addresses an integration may use, in order.
///
/// [order] is the active profile's connectivity order (defaults to all
/// private networks, then direct, then the Traefik route). If the instance has
/// private endpoints or a direct address usable under [order], only those are
/// used: a failing private endpoint never falls back to the Traefik route.
/// Otherwise the Traefik route is used, and only if [order] lists it.
List<ResolvedUrl> apiCandidates(
  ServiceInstance instance,
  UrlSettings settings, {
  IntegrationDefinition? integration,
  UrlResolver resolver = const UrlResolver(),
  List<Connectivity>? order,
}) {
  final effective =
      order ??
      [
        for (final k in _privateOrder) PrivateConnection(k),
        const DirectConnection(),
        const TraefikRoute(),
      ];
  final explicit = resolver.candidates(instance, settings, [
    for (final c in effective)
      if (c is! TraefikRoute) c,
  ]);
  if (explicit.isNotEmpty) return explicit;
  if (!effective.contains(const TraefikRoute())) return const [];
  return resolver.candidates(instance, settings, const [
    TraefikRoute(),
  ], integration: integration);
}

class IntegrationRun {
  const IntegrationRun(this.report, this.at, {this.endpoint});
  final IntegrationReport report;
  final DateTime at;

  /// Address that produced [report], when one was contacted.
  final Uri? endpoint;
}

/// Runs [adapter] against the first usable candidate address.
///
/// A generated URL (built from slug and base domain, never confirmed) must
/// first pass an unauthenticated check, either already recorded in [checks]
/// or run here, before any credentials are sent to it.
Future<IntegrationRun> runIntegration({
  required IntegrationAdapter adapter,
  required ServiceInstance instance,
  required UrlSettings settings,
  required Map<String, String> secrets,
  required Map<Uri, CheckRecord> checks,
  required http.Client rawClient,
  required DateTime Function() clock,
  IntegrationDefinition? integration,
  UrlResolver resolver = const UrlResolver(),
  List<Connectivity>? order,
  http.Client Function(String connectTo)? viaClient,
}) async {
  final candidates = apiCandidates(
    instance,
    settings,
    integration: integration,
    resolver: resolver,
    order: order,
  );
  if (candidates.isEmpty) {
    return IntegrationRun(
      const ReportError(
        ReportErrorKind.unreachable,
        'No address for this service is allowed in the active profile',
      ),
      clock(),
    );
  }
  // Read-only, plus only this adapter's documented login calls.
  IntegrationRun? last;
  for (final url in candidates) {
    // "Traefik over Tailscale" connects to Traefik's private address.
    final base = url.connectTo == null
        ? rawClient
        : (viaClient ?? clientConnectingTo)(url.connectTo!);
    // Read-only, plus only this adapter's documented login calls.
    final client = _NonClosing(
      ReadOnlyClient(base, allowedWrites: adapter.allowedWrites),
    );
    if (url.isGenerated) {
      final previous = checks[url.checkKey]?.result;
      final confirmed = switch (previous) {
        Verified() || Reachable() || NeedsSignIn() => previous,
        _ => await probe(
          ReadOnlyClient(base),
          url.uri,
          integration?.healthCheck ?? const ProbeSpec(),
        ),
      };
      switch (confirmed) {
        case NeedsSignIn():
          return IntegrationRun(
            const ReportError(
              ReportErrorKind.signInRequired,
              'This address is behind Authentik. Add a private endpoint for '
              'API access.',
            ),
            clock(),
            endpoint: url.uri,
          );
        case Unavailable(:final reason) || Unconfigured(:final reason):
          last = IntegrationRun(
            ReportError(
              ReportErrorKind.blocked,
              'The generated address did not answer ($reason), so no '
              'credentials were sent to it',
            ),
            clock(),
            endpoint: url.uri,
          );
          continue;
        default:
          break;
      }
    }
    final report = await runAdapter(
      adapter,
      IntegrationRequest(client: client, base: url.uri, secrets: secrets),
    );
    last = IntegrationRun(report, clock(), endpoint: url.uri);
    if (report is ReportError && report.kind == ReportErrorKind.unreachable) {
      continue;
    }
    return last;
  }
  return last!;
}

/// Prevents adapters from closing the shared client.
class _NonClosing extends http.BaseClient {
  _NonClosing(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {}
}
