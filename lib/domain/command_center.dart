import 'package:pulse_metrics/pulse_metrics.dart';

import '../core/format.dart';
import '../core/health/health_result.dart';
import 'catalog.dart';
import 'connectivity.dart';
import 'freshness.dart';
import 'integration.dart';
import 'profile.dart';
import 'service_instance.dart';
import 'url_resolver.dart';
import 'url_settings.dart';

/// A Command Center result. Results only search and navigate: none of them
/// performs an operation on infrastructure.
sealed class CommandResult {
  const CommandResult(this.title, this.subtitle);
  final String title;
  final String subtitle;
}

/// Opens a service in the external browser.
class OpenServiceResult extends CommandResult {
  OpenServiceResult(this.instance, this.uri)
    : super('Open ${instance.displayName}', uri.toString());
  final ServiceInstance instance;
  final Uri uri;
}

/// Shows a service's detail screen.
class ShowServiceResult extends CommandResult {
  ShowServiceResult(this.instance, String subtitle)
    : super(instance.displayName, subtitle);
  final ServiceInstance instance;
}

/// A catalog integration that has not been added yet.
class AddServiceResult extends CommandResult {
  AddServiceResult(this.integration)
    : super(
        'Add ${integration.name}',
        'From the catalog · ${integration.description}',
      );
  final IntegrationDefinition integration;
}

/// Goes to a screen.
class NavigateResult extends CommandResult {
  const NavigateResult(super.title, super.subtitle, this.route);
  final String route;
}

/// Information only, for example a feature that is not available yet.
class InfoResult extends CommandResult {
  const InfoResult(super.title, super.subtitle);
}

/// A monitored host as the Command Center sees it.
class HostView {
  const HostView({
    required this.id,
    required this.name,
    required this.snapshot,
    required this.freshness,
  });
  final String id;
  final String name;
  final HostSnapshot? snapshot;
  final DataFreshness freshness;
}

class CommandContext {
  const CommandContext({
    this.hosts = const [],
    required this.instances,
    required this.integrations,
    required this.settings,
    required this.checks,
    required this.now,
    this.resolver = const UrlResolver(),
    this.profile,
  });

  final List<ServiceInstance> instances;
  final List<HostView> hosts;
  final List<IntegrationDefinition> integrations;
  final UrlSettings settings;
  final Map<Uri, CheckRecord> checks;
  final DateTime now;
  final UrlResolver resolver;

  /// Active profile; decides which address "Open" uses.
  final NexusProfile? profile;

  IntegrationDefinition? integrationOf(ServiceInstance i) {
    for (final d in integrations) {
      if (d.slug == i.integrationSlug) return d;
    }
    return null;
  }

  /// The address to use for [i]: the active profile's choice when a profile
  /// is given, otherwise the Traefik route.
  ResolvedUrl? routeOf(ServiceInstance i) {
    final p = profile;
    if (p != null) {
      return chooseEndpoint(
        i,
        profileCandidates(
          i,
          settings,
          p,
          integration: integrationOf(i),
          resolver: resolver,
        ),
        checks,
      )?.url;
    }
    return switch (resolver.resolve(
      i,
      settings,
      const TraefikRoute(),
      integration: integrationOf(i),
    )) {
      final ResolvedUrl url => url,
      NotResolvable() => null,
    };
  }

  HealthResult? lastResult(ServiceInstance i) {
    final route = routeOf(i);
    return route == null ? null : checks[route.checkKey]?.result;
  }
}

const _screens = [
  NavigateResult('Dashboard', 'Overview and widgets', '/dashboard'),
  NavigateResult('Catalog', 'Browse and add services', '/catalog'),
  NavigateResult(
    'Settings',
    'Base domain, profile import, backup',
    '/settings',
  ),
  NavigateResult(
    'Edit dashboard',
    'Widgets, layouts and refresh',
    '/dashboard/edit',
  ),
  NavigateResult('Activity', 'Timeline of outages and changes', '/timeline'),
  NavigateResult('Diagnostics', 'Why something is unreachable', '/diagnostics'),
];

final _hostWords = RegExp(
  r'\b(storage|disk|disks|cpu|ram|memory|swap|load|uptime|host|hosts|temperature|smart|gpu)\b',
);
final _containerWords = RegExp(
  r'\b(container|containers|stopped|docker|compose)\b',
);
final _unhealthyWords = RegExp(
  r'\b(unhealthy|down|unavailable|failing|failed|offline|broken)\b',
);
final _networkWords = RegExp(
  r'\b(network|connectivity|connection|tailscale|vpn|latency|speed)\b',
);
final _alertWords = RegExp(r'\b(alert|alerts|notification|notifications)\b');
final _settingsWords = RegExp(
  r'\b(settings|profile|domain|import|export|backup)\b',
);
final _verbs = RegExp(r'^(open|launch|find|show|go to|goto|search)\s+');
final _filler = RegExp(r'\b(nexus|the|my|status|check|me|all|services?)\b');

/// Searches services, screens and topics for [rawQuery].
List<CommandResult> searchCommands(String rawQuery, CommandContext ctx) {
  final query = rawQuery.trim().toLowerCase();
  if (query.isEmpty) {
    return [
      for (final i in ctx.instances.where((i) => i.favorite))
        if (ctx.routeOf(i) case final route?) OpenServiceResult(i, route.uri),
      ..._screens,
    ];
  }

  final verb = _verbs.firstMatch(query)?.group(1);
  final subject = query.replaceFirst(_verbs, '').trim();
  final results = <CommandResult>[];

  if (_unhealthyWords.hasMatch(query)) results.addAll(_unhealthy(ctx));
  if (_hostWords.hasMatch(query)) results.addAll(_hostResults(query, ctx));
  if (_containerWords.hasMatch(query)) {
    results.addAll(_containerResults(query, ctx));
  }
  if (_networkWords.hasMatch(query)) results.add(_network(ctx));
  if (_alertWords.hasMatch(query)) {
    results.add(
      const InfoResult('Alerts are not available yet', 'Alerts arrive in M7.'),
    );
  }
  if (_settingsWords.hasMatch(query)) results.add(_screens[2]);
  if (RegExp(r'\b(timeline|history|activity|events|outages?)\b')
      .hasMatch(query)) {
    results.add(_screens[4]);
  }
  if (RegExp(r'\b(diagnos\w*|reach\w*|unreachable|vpn|unbraid|proton)\b')
      .hasMatch(query)) {
    results.add(_screens[5]);
  }

  final term = subject.replaceAll(_filler, ' ').trim();
  if (term.isNotEmpty) {
    final scored = <(int, ServiceInstance)>[
      for (final i in ctx.instances)
        if (_score(term, [
              i.displayName,
              i.slug,
              ctx.integrationOf(i)?.name ?? '',
            ])
            case final s when s > 0)
          (s, i),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, i) in scored) {
      final route = ctx.routeOf(i);
      final open = route == null ? null : OpenServiceResult(i, route.uri);
      final show = ShowServiceResult(
        i,
        route == null
            ? 'No address resolved yet'
            : '${effectiveCategory(i, ctx.integrationOf(i))} · ${route.uri}',
      );
      // "open X" puts the launch first; otherwise the detail screen.
      if (verb == 'open' || verb == 'launch') {
        results.addAll([?open, show]);
      } else {
        results.addAll([show, ?open]);
      }
    }
    final added = ctx.instances.map((i) => i.integrationSlug).toSet();
    for (final d in ctx.integrations) {
      if (!added.contains(d.slug) &&
          _score(term, [d.name, d.slug, d.description]) > 0) {
        results.add(AddServiceResult(d));
      }
    }
    for (final s in _screens) {
      if (_score(term, [s.title]) > 0 && !results.contains(s)) results.add(s);
    }
  }

  if (results.isEmpty) {
    results.add(
      InfoResult(
        'Nothing matches "${rawQuery.trim()}"',
        'Try a service name, "unhealthy", "storage" or "settings".',
      ),
    );
  }
  return results.take(30).toList();
}

List<CommandResult> _hostResults(String query, CommandContext ctx) {
  if (ctx.hosts.isEmpty) {
    return const [
      InfoResult(
        'No monitoring agent configured',
        'Add the Nexus Pulse agent in Settings → Monitoring to see CPU, '
            'memory, storage and uptime.',
      ),
      NavigateResult('Settings', 'Add a monitoring agent', '/settings'),
    ];
  }
  final wantsStorage = RegExp(r'\b(storage|disk|disks)\b').hasMatch(query);
  final wantsCpu = RegExp(r'\b(cpu|load|temperature)\b').hasMatch(query);
  final wantsMemory = RegExp(r'\b(ram|memory|swap)\b').hasMatch(query);
  final all = !wantsStorage && !wantsCpu && !wantsMemory;
  final out = <CommandResult>[];
  for (final h in ctx.hosts) {
    final s = h.snapshot;
    if (s == null) {
      out.add(
        InfoResult(
          '${h.name}: no reading yet',
          'The agent has not answered yet. Nothing is estimated.',
        ),
      );
    } else {
      final parts = <String>[
        if (wantsCpu || all) _cpuLine(s),
        if (wantsMemory || all) _memoryLine(s),
        if (wantsStorage || all) _storageLine(s),
        if (all)
          switch (s.host.uptimeSeconds) {
            Measured(:final value) => 'Up ${formatUptime(value)}',
            _ => 'Uptime unavailable',
          },
      ];
      final age = h.freshness == DataFreshness.live
          ? ''
          : ' (${h.freshness.label.toLowerCase()})';
      out.add(InfoResult('${h.name}$age', parts.join(' · ')));
    }
    out.add(
      NavigateResult(
        '${h.name} details',
        'Full system information',
        '/host/${h.id}',
      ),
    );
  }
  return out;
}

String _cpuLine(HostSnapshot s) => switch (s.cpu.utilizationPercent) {
  Measured(:final value) => 'CPU ${formatPercent(value)}',
  _ => 'CPU unavailable',
};

String _memoryLine(HostSnapshot s) => switch (s.memory.utilizationPercent) {
  final double p => 'RAM ${formatPercent(p)}',
  null => 'RAM unavailable',
};

String _storageLine(HostSnapshot s) => switch (s.storage) {
  Measured(:final value) when value.isEmpty => 'No data filesystems',
  Measured(:final value) =>
    value
        .map(
          (m) =>
              '${m.mountPoint} ${formatPercent(m.utilizationPercent)} used, '
              '${formatBytes(m.availableBytes)} free',
        )
        .join('; '),
  _ => 'Storage unavailable',
};

List<CommandResult> _containerResults(String query, CommandContext ctx) {
  if (ctx.hosts.isEmpty) {
    return const [
      InfoResult(
        'No monitoring agent configured',
        'Container status comes from the Nexus Pulse agent with container '
            'monitoring enabled. Add the agent in Settings → Monitoring.',
      ),
    ];
  }
  final wantStopped = RegExp(r'\b(stopped|exited|dead)\b').hasMatch(query);
  final wantUnhealthy = _unhealthyWords.hasMatch(query);
  final out = <CommandResult>[];
  for (final h in ctx.hosts) {
    final containers = h.snapshot?.containers;
    switch (containers) {
      case null:
        out.add(
          InfoResult('${h.name}: no reading yet', 'Nothing is estimated.'),
        );
      case Unsupported(:final reason) || NotAvailable(:final reason):
        out.add(InfoResult('${h.name}: container status unavailable', reason));
      case Measured(:final value):
        final counts = ContainerCounts.of(value);
        final age = h.freshness == DataFreshness.live
            ? ''
            : ' (${h.freshness.label.toLowerCase()})';
        final matches = value
            .where(
              (c) => wantStopped
                  ? c.isStopped
                  : wantUnhealthy
                  ? c.isUnhealthy || c.isRestarting
                  : false,
            )
            .toList();
        if (wantStopped || wantUnhealthy) {
          final what = wantStopped ? 'stopped' : 'unhealthy';
          out.add(
            InfoResult(
              '${h.name}$age: ${matches.length} $what container${matches.length == 1 ? '' : 's'}',
              matches.isEmpty
                  ? 'None right now.'
                  : matches.map((c) => '${c.name} (${c.status})').join(', '),
            ),
          );
        } else {
          out.add(
            InfoResult(
              '${h.name}$age: ${counts.running} of ${counts.total} containers running',
              '${counts.stopped} stopped · ${counts.unhealthy} unhealthy · '
                  '${counts.restarting} restarting',
            ),
          );
        }
        out.add(
          NavigateResult(
            '${h.name} containers',
            'Read-only container list',
            '/host/${h.id}/containers'
                '${wantStopped
                    ? '?filter=stopped'
                    : wantUnhealthy
                    ? '?filter=unhealthy'
                    : ''}',
          ),
        );
    }
  }
  return out;
}

List<CommandResult> _unhealthy(CommandContext ctx) {
  final checked = ctx.instances.where((i) => ctx.lastResult(i) != null);
  if (checked.isEmpty) {
    return const [
      InfoResult(
        'No services checked yet',
        'Use "Check all" on the dashboard first.',
      ),
    ];
  }
  final down = checked.where((i) => ctx.lastResult(i) is Unavailable).toList();
  if (down.isEmpty) {
    return const [
      InfoResult(
        'No unavailable services',
        'Every checked service answered on its last check.',
      ),
    ];
  }
  return [
    for (final i in down)
      ShowServiceResult(
        i,
        'Unavailable: ${(ctx.lastResult(i)! as Unavailable).reason}',
      ),
  ];
}

InfoResult _network(CommandContext ctx) {
  final freshness = freshnessOf(ctx.checks.values, now: ctx.now);
  final summary = HealthSummary.of(ctx.instances.map(ctx.lastResult));
  final detail = switch (freshness) {
    DataFreshness.unchecked =>
      'No checks yet. Use "Check all" on the dashboard.',
    DataFreshness.disconnected =>
      'No service answered on the last checks: the phone may be offline or '
          'off the VPN.',
    DataFreshness.stale => 'Last checks are stale. ${summary.headline}.',
    DataFreshness.live => '${summary.headline}.',
  };
  return InfoResult(
    'Connectivity: ${freshness.label}',
    '$detail Network throughput and latency arrive in M4 and M6.',
  );
}

/// 0 means no match. Higher is better.
int _score(String term, List<String> fields) {
  var best = 0;
  for (final raw in fields) {
    final f = raw.toLowerCase();
    if (f.isEmpty) continue;
    final s = f == term
        ? 100
        : f.startsWith(term)
        ? 80
        : f.split(RegExp(r'[\s\-_.]+')).any((w) => w.startsWith(term))
        ? 60
        : f.contains(term)
        ? 40
        : 0;
    if (s > best) best = s;
  }
  return best;
}
