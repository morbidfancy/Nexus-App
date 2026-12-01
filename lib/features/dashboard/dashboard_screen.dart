import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import '../../data/app_config.dart';
import '../../domain/catalog.dart';
import '../../domain/connectivity.dart';
import '../../domain/dashboard.dart';
import '../../domain/freshness.dart';
import '../../domain/service_instance.dart';
import '../../domain/url_resolver.dart';
import '../../integrations/adapter.dart';
import '../../state/diagnostics.dart';
import '../../state/timeline.dart';
import '../../state/auto_profile.dart';
import '../../state/providers.dart';
import '../host/host_widgets.dart';
import '../../ui/widgets.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  Timer? _timer;
  Duration? _interval;
  late final AppLifecycleListener _lifecycle;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    // Auto-refresh only while the app is in the foreground, to respect
    // Android background limits and battery.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_refreshHosts()),
    );
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _foreground = true;
        ref.invalidate(vpnProvider);
        unawaited(_refreshHosts());
        _schedule(_interval, runNow: _interval != null);
      },
      onPause: () {
        _foreground = false;
        _timer?.cancel();
      },
    );
  }

  // Monitoring is core: load cached readings, then fetch once on open even
  // when service checks are manual.
  Future<void> _refreshHosts() async {
    await ref.read(timelineProvider.notifier).load();
    await ref.read(autoProfileProvider.notifier).evaluate();
    final metrics = ref.read(hostMetricsProvider.notifier);
    await metrics.loadCache();
    await metrics.refreshAll();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _schedule(Duration? interval, {bool runNow = false}) {
    _timer?.cancel();
    _interval = interval;
    if (interval == null || !_foreground) return;
    if (runNow) unawaited(_checkAll());
    _timer = Timer.periodic(interval, (_) => unawaited(_checkAll()));
  }

  Future<void> _checkAll() async {
    // Pick the profile first, so the checks use the right addresses.
    await ref.read(autoProfileProvider.notifier).evaluate();
    final hosts = ref.read(hostMetricsProvider.notifier).refreshAll();
    if (ref.read(checkingProvider).isEmpty) {
      await ref.read(healthChecksProvider.notifier).checkAll();
    }
    final alerts = ref.read(alertsProvider.notifier).refreshAll();
    // After the unauthenticated checks, so generated URLs are confirmed first.
    await ref.read(integrationReportsProvider.notifier).fetchAll();
    await hosts;
    await alerts;
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(configProvider);
    final interval = config.value?.dashboard.active.refreshInterval;
    if (config.hasValue && interval != _interval) {
      _interval = interval;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _schedule(interval, runNow: interval != null),
      );
    }
    final checking = ref.watch(checkingProvider).isNotEmpty;
    final hasInstances = config.value?.instances.isNotEmpty ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(config.value?.dashboard.active.name ?? 'Dashboard'),
        actions: [
          if (config.value case final value?)
            PopupMenuButton<String>(
              tooltip: 'Switch profile',
              initialValue: value.profiles.activeId,
              onSelected: (id) async {
                if (id == '__edit') {
                  unawaited(context.push('/profiles'));
                  return;
                }
                await ref.read(configProvider.notifier).setActiveProfile(id);
                unawaited(_checkAll());
              },
              itemBuilder: (_) => [
                for (final p in value.profiles.profiles)
                  PopupMenuItem(value: p.id, child: Text(p.name)),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: '__edit',
                  child: Text('Edit profiles…'),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Chip(
                  avatar: const Icon(Icons.swap_horiz, size: 16),
                  label: Text(value.profiles.active.name),
                ),
              ),
            ),
          IconButton(
            tooltip: 'Command Center',
            icon: const Icon(Icons.search),
            onPressed: () => unawaited(context.push('/command')),
          ),
          if (hasInstances)
            IconButton(
              tooltip: 'Check all services',
              onPressed: checking ? null : () => unawaited(_checkAll()),
              icon: checking
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check),
            ),
          IconButton(
            tooltip: 'Edit dashboard',
            icon: const Icon(Icons.tune),
            onPressed: () => unawaited(context.push('/dashboard/edit')),
          ),
        ],
      ),
      body: switch (config) {
        AsyncData(:final value) => RefreshIndicator(
          onRefresh: _checkAll,
          child: _Body(
            value.copyWith(
              instances: value.instances
                  .where(
                    (i) =>
                        !value.profiles.active.hiddenInstanceIds.contains(i.id),
                  )
                  .toList(),
            ),
          ),
        ),
        AsyncError(:final error) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Could not load settings: $error'),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body(this.config);
  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = config.dashboard.active;
    final visible = layout.visibleWidgets;

    // Pair consecutive compact widgets; wide ones take a full row.
    final rows = <List<DashboardWidgetConfig>>[];
    for (final w in visible) {
      if (w.size == WidgetSize.compact &&
          rows.isNotEmpty &&
          rows.last.length == 1 &&
          rows.last.single.size == WidgetSize.compact) {
        rows.last.add(w);
      } else {
        rows.add([w]);
      }
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(12),
      children: [
        const _VpnBanner(),
        if (config.url.baseDomain == null)
          const _Notice(
            'No base domain set. Generated service URLs need one: set it in '
            'Settings or import a profile.',
          ),
        if (visible.isEmpty)
          const _Notice(
            'All widgets are hidden. Use Edit dashboard to show some.',
          ),
        for (final row in rows)
          row.length == 1
              ? _WidgetCard(row.single.kind, config)
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final w in row)
                        Expanded(child: _WidgetCard(w.kind, config)),
                    ],
                  ),
                ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(16), child: Text(text)),
  );
}

class _WidgetCard extends ConsumerWidget {
  const _WidgetCard(this.kind, this.config);
  final WidgetKind kind;
  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(kind.label, style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            if (!kind.source.available)
              _UnavailableBody(kind.source)
            else if (kind.source == DataSource.hostMonitoring ||
                kind.source == DataSource.containerMonitoring)
              HostWidgetBody(kind, config)
            else
              switch (kind) {
                WidgetKind.infrastructureHealth => _HealthBody(config),
                WidgetKind.serviceAvailability => _InstanceList(
                  config.instances,
                  empty: 'No services yet. Add them from the Catalog.',
                ),
                WidgetKind.favorites => _InstanceList(
                  config.instances.where((i) => i.favorite).toList(),
                  empty: 'Star a service to pin it here.',
                ),
                WidgetKind.recent => _InstanceList(
                  recentInstances(config.instances),
                  empty: 'Services you open appear here.',
                ),
                WidgetKind.servicesByCategory => _ByCategory(config),
                WidgetKind.activeAlerts => const _AlertsBody(),
                _ => _UnavailableBody(kind.source),
              },
          ],
        ),
      ),
    );
  }
}

/// Shown for data sources that do not exist yet. Never shows a number.
class _UnavailableBody extends StatelessWidget {
  const _UnavailableBody(this.source);
  final DataSource source;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(
        Icons.hourglass_empty,
        size: 18,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          'Unavailable · arrives in ${source.arrivesIn}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  );
}

class _HealthBody extends ConsumerWidget {
  const _HealthBody(this.config);
  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checks = ref.watch(healthChecksProvider);
    final now = ref.watch(clockProvider)();
    final resolver = ref.watch(resolverProvider);
    final registry = ref.watch(registryProvider);
    final interval = config.dashboard.active.refreshInterval;

    // The address each service uses under the active profile.
    final routes = [
      for (final i in config.instances)
        if (chooseEndpoint(
              i,
              profileCandidates(
                i,
                config.url,
                config.profiles.active,
                integration: registry.lookup(i.integrationSlug),
                resolver: resolver,
              ),
              checks,
            )
            case final choice?)
          choice.url.checkKey,
    ];
    final summary = HealthSummary.of(routes.map((u) => checks[u]?.result));
    final records = [for (final u in routes) ?checks[u]];
    final freshness = freshnessOf(records, now: now, refreshInterval: interval);
    final last = records.isEmpty
        ? null
        : records.map((r) => r.at).reduce((a, b) => a.isAfter(b) ? a : b);

    final theme = Theme.of(context);
    final color = switch (freshness) {
      DataFreshness.disconnected => theme.colorScheme.error,
      DataFreshness.stale => Colors.amber.shade700,
      DataFreshness.live =>
        summary.unavailable > 0
            ? theme.colorScheme.error
            : Colors.green.shade600,
      DataFreshness.unchecked => theme.colorScheme.onSurfaceVariant,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.circle, size: 12, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                config.instances.isEmpty
                    ? 'No services yet. Add them from the Catalog.'
                    : summary.headline,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          [
            freshness.label,
            if (last != null) 'last check ${_ago(now.difference(last))}',
            interval == null
                ? 'manual refresh'
                : 'refresh every ${refreshLabel(interval)}',
          ].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
        if (freshness == DataFreshness.disconnected)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'No service answered. The phone may be offline or off the VPN.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        if (summary.checked > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 12,
              children: [
                Text('${summary.verified} verified'),
                Text('${summary.reachable + summary.needsSignIn} reachable'),
                Text('${summary.unavailable} unavailable'),
                if (summary.unchecked > 0)
                  Text('${summary.unchecked} not checked'),
              ],
            ),
          ),
      ],
    );
  }

  static String _ago(Duration d) => d.inSeconds < 60
      ? '${d.inSeconds} s ago'
      : d.inMinutes < 60
      ? '${d.inMinutes} min ago'
      : '${d.inHours} h ago';
}

class _ByCategory extends ConsumerWidget {
  const _ByCategory(this.config);
  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final registry = ref.watch(registryProvider);
    if (config.instances.isEmpty) {
      return const Text('No services yet. Add them from the Catalog.');
    }
    final byCategory = <String, List<ServiceInstance>>{};
    for (final i in config.instances) {
      final cat = effectiveCategory(i, registry.lookup(i.integrationSlug));
      (byCategory[cat] ??= []).add(i);
    }
    final order = knownCategories(config.instances);
    final categories = byCategory.keys.toList()
      ..sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final cat in categories) ...[
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(cat, style: Theme.of(context).textTheme.labelLarge),
          ),
          _InstanceList(byCategory[cat]!, empty: ''),
        ],
      ],
    );
  }
}

class _InstanceList extends StatelessWidget {
  const _InstanceList(this.instances, {required this.empty});
  final List<ServiceInstance> instances;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (instances.isEmpty) {
      return Text(empty, style: Theme.of(context).textTheme.bodySmall);
    }
    return Column(children: [for (final i in instances) _InstanceTile(i)]);
  }
}

class _InstanceTile extends ConsumerWidget {
  const _InstanceTile(this.instance);
  final ServiceInstance instance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider).requireValue;
    final integration = ref
        .watch(registryProvider)
        .lookup(instance.integrationSlug);
    final checks = ref.watch(healthChecksProvider);
    final choice = chooseEndpoint(
      instance,
      profileCandidates(
        instance,
        config.url,
        config.profiles.active,
        integration: integration,
        resolver: ref.watch(resolverProvider),
      ),
      checks,
    );
    final muted = Theme.of(context).textTheme.bodySmall;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(integrationIcon(integration?.icon ?? 'apps')),
      title: Row(
        children: [
          Flexible(child: Text(instance.displayName)),
          if (instance.favorite) ...[
            const SizedBox(width: 6),
            const Icon(Icons.star, size: 14),
          ],
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (choice == null)
            Text(
              'No address allowed in the ${config.profiles.active.name} profile',
            )
          else
            Text(choice.url.uri.toString(), overflow: TextOverflow.ellipsis),
          if (choice != null && (choice.isFallback || choice.usesPublicRoute))
            Text(
              [
                if (choice.isFallback) 'fallback address',
                if (choice.usesPublicRoute) 'public route',
              ].join(' · '),
              style: muted?.copyWith(color: Colors.amber.shade700),
            ),
          if (ref.watch(integrationReportsProvider)[instance.id]?.report
              case final report?)
            _ReportSummary(report),
        ],
      ),
      trailing: choice == null
          ? null
          : UrlStateChip(
              urlState(choice.url, checks[choice.url.checkKey]?.result),
            ),
      onTap: () => unawaited(context.push('/instance/${instance.id}')),
    );
  }
}

/// One line summarizing an integration report on the dashboard.
class _ReportSummary extends StatelessWidget {
  const _ReportSummary(this.report);
  final IntegrationReport report;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (text, color) = switch (report) {
      ReportOk(:final errors) when errors > 0 => (
        '$errors error${errors == 1 ? '' : 's'}',
        scheme.error,
      ),
      ReportOk(:final warnings) when warnings > 0 => (
        '$warnings warning${warnings == 1 ? '' : 's'}',
        Colors.amber.shade700,
      ),
      ReportOk() => ('Integration OK', Colors.green.shade600),
      ReportError(:final kind) => (kind.label, scheme.error),
    };
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
    );
  }
}

/// Shown while a VPN app (such as unbraid) is active and the profile or
/// settings may route services through its exit.
class _VpnBanner extends ConsumerWidget {
  const _VpnBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vpn = ref.watch(vpnProvider).value ?? const [];
    final config = ref.watch(configProvider).value;
    if (vpn.isEmpty || config == null) return const SizedBox.shrink();
    final profile = config.profiles.active;
    final hasViaTs = config.url.traefikAddresses.containsKey('tailscale');
    final remote = config.profiles.profiles
        .where((p) => !p.allowsPublicRoute && p.id != profile.id)
        .firstOrNull;
    if (!profile.allowsPublicRoute && hasViaTs) return const SizedBox.shrink();
    return Card(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A VPN app is active (${vpn.join(', ')})',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              [
                if (profile.allowsPublicRoute)
                  'The ${profile.name} profile may send services out through '
                      'the VPN exit.',
                if (!hasViaTs)
                  'Set Traefik’s Tailscale address to reach services through '
                      'Tailscale.',
              ].join(' '),
            ),
            Wrap(
              spacing: 8,
              children: [
                if (profile.allowsPublicRoute && remote != null)
                  TextButton(
                    onPressed: () => ref
                        .read(configProvider.notifier)
                        .setActiveProfile(remote.id),
                    child: Text('Switch to ${remote.name}'),
                  ),
                TextButton(
                  onPressed: () => unawaited(context.push('/diagnostics')),
                  child: const Text('Diagnose'),
                ),
                if (!hasViaTs)
                  TextButton(
                    onPressed: () => context.go('/settings'),
                    child: const Text('Settings'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Active alerts from every agent; tap to open the alerts screen.
class _AlertsBody extends ConsumerWidget {
  const _AlertsBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider).value;
    final alerts = ref.watch(alertsProvider);
    final theme = Theme.of(context);
    final hosts = config?.hosts ?? const [];
    final active = [
      for (final h in hosts)
        for (final a in alerts[h.id]?.report?.active ?? const <ActiveAlert>[])
          (h.name, a),
    ];
    final unknown = hosts.where((h) => alerts[h.id]?.report == null).length;
    return InkWell(
      onTap: () => unawaited(context.push('/alerts')),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hosts.isEmpty)
            const Text('Pair a monitoring agent to receive alerts.')
          else if (active.isEmpty)
            Row(
              children: [
                const Icon(Icons.check_circle_outline, size: 18),
                const SizedBox(width: 8),
                Text(
                  unknown == hosts.length
                      ? 'No alert data yet'
                      : 'No active alerts',
                ),
              ],
            ),
          for (final (host, a) in active.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hosts.length > 1 ? '$host: ${a.title}' : a.title,
                    ),
                  ),
                ],
              ),
            ),
          if (active.length > 5)
            Text(
              '${active.length - 5} more',
              style: TextStyle(color: theme.hintColor),
            ),
          if (unknown > 0 && unknown < hosts.length)
            Text(
              '$unknown host${unknown == 1 ? '' : 's'} not reporting alerts',
              style: TextStyle(color: theme.hintColor),
            ),
        ],
      ),
    );
  }
}
