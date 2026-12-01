import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/diagnostics/trace.dart';
import '../core/health/probe.dart';
import '../core/net/read_only_client.dart';
import '../domain/diagnosis.dart';
import '../domain/integration.dart';
import '../domain/profile.dart';
import '../domain/service_instance.dart';
import '../domain/url_resolver.dart';
import 'providers.dart';

/// VPN interfaces on the phone right now. Invalidate to re-check.
final vpnProvider = FutureProvider<List<String>>((ref) => vpnInterfaces());

class DiagnosticEntry {
  const DiagnosticEntry({
    required this.subject,
    required this.path,
    required this.uri,
    required this.trace,
    required this.finding,
    this.connectTo,
    this.instanceId,
    this.hostId,
  });
  final String subject;
  final String path;
  final Uri uri;
  final String? connectTo;
  final EndpointTrace trace;
  final Finding finding;
  final String? instanceId;
  final String? hostId;
}

class DiagnosticReport {
  const DiagnosticReport({
    required this.at,
    required this.profileName,
    required this.vpn,
    required this.environment,
    required this.entries,
  });
  final DateTime at;
  final String profileName;
  final List<String> vpn;
  final List<Finding> environment;
  final List<DiagnosticEntry> entries;

  /// Plain-text report to copy. Contains addresses but never credentials.
  String toText() {
    final b = StringBuffer()
      ..writeln('Nexus Pulse diagnostics · ${at.toUtc().toIso8601String()}')
      ..writeln(
        'Profile: $profileName · VPN: ${vpn.isEmpty ? 'none' : vpn.join(', ')}',
      )
      ..writeln();
    for (final f in environment) {
      b.writeln('[${f.verdict.name}] ${f.title}: ${f.detail}');
      for (final s in f.suggestions) {
        b.writeln('  - $s');
      }
    }
    for (final e in entries) {
      final t = e.trace;
      b
        ..writeln()
        ..writeln('${e.subject} · ${e.path}')
        ..writeln(
          '  URL: ${e.uri}${e.connectTo == null ? '' : ' (connect to ${e.connectTo})'}',
        )
        ..writeln(
          '  DNS: ${t.dns.error ?? [for (final (i, a) in t.dns.addresses.indexed) '${a.address} (${t.dns.kinds[i].label})'].join(', ')}',
        );
      if (t.tcp case final tcp?) {
        b.writeln(
          '  TCP ${tcp.address}:${tcp.port}: ${tcp.ok ? 'connected in ${tcp.latency?.inMilliseconds} ms' : tcp.error}',
        );
      }
      b.writeln(
        '  [${e.finding.verdict.name}] ${e.finding.title}: ${e.finding.detail}',
      );
      for (final s in e.finding.suggestions) {
        b.writeln('  - $s');
      }
    }
    return b.toString();
  }
}

final diagnosticsProvider =
    NotifierProvider<Diagnostics, AsyncValue<DiagnosticReport>?>(
      Diagnostics.new,
    );

class Diagnostics extends Notifier<AsyncValue<DiagnosticReport>?> {
  @override
  AsyncValue<DiagnosticReport>? build() => null;

  /// Traces every address the active profile allows, plus monitoring agents.
  /// Optionally limited to one service.
  Future<void> run({String? onlyInstanceId}) async {
    state = const AsyncLoading();
    final config = await ref.read(configProvider.future);
    ref.invalidate(vpnProvider);
    final vpn = await ref.read(vpnProvider.future);
    final profile = config.profiles.active;
    final registry = ref.read(registryProvider);
    final resolver = ref.read(resolverProvider);
    final hasViaTs = config.url.traefikAddresses.containsKey(
      NetworkKind.tailscale.name,
    );

    final jobs = <Future<DiagnosticEntry>>[];
    for (final i in config.instances) {
      if (onlyInstanceId != null && i.id != onlyInstanceId) continue;
      final def = registry.lookup(i.integrationSlug);
      if (def?.type == IntegrationType.link) continue;
      for (final c in profile.order) {
        final r = resolver.resolve(i, config.url, c, integration: def);
        if (r is! ResolvedUrl) continue;
        jobs.add(
          _trace(
            subject: i.displayName,
            path: connectivityLabel(c),
            url: r,
            spec: def?.healthCheck ?? const ProbeSpec(),
            context: TraceContext(
              source: r.source,
              vpnActive: vpn.isNotEmpty,
              kind: switch (c) {
                PrivateConnection(:final kind) ||
                TraefikVia(:final kind) => kind,
                _ => null,
              },
              hasTraefikTailscaleAddress: hasViaTs,
            ),
            instanceId: i.id,
          ),
        );
      }
    }
    if (onlyInstanceId == null) {
      for (final h in config.hosts) {
        final uri = Uri.tryParse(h.url);
        if (uri == null) continue;
        jobs.add(
          _trace(
            subject: '${h.name} (monitoring agent)',
            path: h.kind.label,
            url: ResolvedUrl(uri, UrlSource.private),
            spec: const ProbeSpec(
              path: '/v1/health',
              expectJson: true,
              versionField: 'agentVersion',
            ),
            context: TraceContext(
              source: UrlSource.private,
              vpnActive: vpn.isNotEmpty,
              kind: h.kind,
              isAgent: true,
              hasTraefikTailscaleAddress: hasViaTs,
            ),
            hostId: h.id,
          ),
        );
      }
    }
    final entries = await Future.wait(jobs);
    state = AsyncData(
      DiagnosticReport(
        at: ref.read(clockProvider)(),
        profileName: profile.name,
        vpn: vpn,
        environment: environmentFindings(
          vpnInterfaces: vpn,
          profileAllowsPublicRoute: profile.allowsPublicRoute,
          profileName: profile.name,
          hasTraefikTailscaleAddress: hasViaTs,
        ),
        entries: entries,
      ),
    );
  }

  Future<DiagnosticEntry> _trace({
    required String subject,
    required String path,
    required ResolvedUrl url,
    required ProbeSpec spec,
    required TraceContext context,
    String? instanceId,
    String? hostId,
  }) async {
    final client = url.connectTo == null
        ? ref.read(httpClientProvider)
        : ReadOnlyClient(ref.read(viaClientProvider)(url.connectTo!));
    final trace = await traceEndpoint(
      uri: url.uri,
      connectTo: url.connectTo,
      client: client,
      spec: spec,
    );
    return DiagnosticEntry(
      subject: subject,
      path: path,
      uri: url.uri,
      connectTo: url.connectTo,
      trace: trace,
      finding: diagnose(trace, context),
      instanceId: instanceId,
      hostId: hostId,
    );
  }
}
