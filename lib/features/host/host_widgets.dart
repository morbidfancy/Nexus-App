import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import '../../data/app_config.dart';
import '../../domain/dashboard.dart';
import '../../domain/freshness.dart';
import '../../domain/host_status.dart';
import '../../domain/monitored_host.dart';
import '../../state/providers.dart';
import '../../core/format.dart';

/// Shows a metric's value, or why there is none. Never shows a guess.
class MetricText extends StatelessWidget {
  const MetricText(this.metric, this.format, {this.style, super.key});
  final Metric<Object?> metric;
  final String Function(Object? value) format;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall;
    return switch (metric) {
      Measured(:final value) => Text(format(value), style: style),
      Unsupported(:final reason) => Text('Unsupported · $reason', style: muted),
      NotAvailable(:final reason) => Text(
        'Unavailable · $reason',
        style: muted,
      ),
    };
  }
}

/// Resolves which host a widget shows and how fresh its data is.
/// State and freshness of one host.
({HostState? state, DataFreshness freshness}) hostView(
  WidgetRef ref,
  AppConfig config,
  MonitoredHost host,
) {
  final state = ref.watch(hostMetricsProvider)[host.id];
  final freshness = state == null
      ? DataFreshness.unchecked
      : hostFreshness(
          state,
          now: ref.watch(clockProvider)(),
          refreshInterval: config.dashboard.active.refreshInterval,
        );
  return (state: state, freshness: freshness);
}

/// Body of a host widget on the dashboard. With several hosts, each gets a
/// labelled section.
class HostWidgetBody extends ConsumerWidget {
  const HostWidgetBody(this.kind, this.config, {super.key});
  final WidgetKind kind;
  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = Theme.of(context).textTheme.bodySmall;
    if (config.hosts.isEmpty) {
      return Text(
        'No monitoring agent configured. Add one in Settings → Monitoring.',
        style: muted,
      );
    }
    final many = config.hosts.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final host in config.hosts)
          Padding(
            padding: EdgeInsets.only(bottom: many ? 8 : 0),
            child: _OneHost(
              kind: kind,
              config: config,
              host: host,
              labelled: many,
            ),
          ),
      ],
    );
  }
}

class _OneHost extends ConsumerWidget {
  const _OneHost({
    required this.kind,
    required this.config,
    required this.host,
    required this.labelled,
  });
  final WidgetKind kind;
  final AppConfig config;
  final MonitoredHost host;
  final bool labelled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:state, :freshness) = hostView(ref, config, host);
    final t = Theme.of(context).textTheme;
    final snapshot = state?.snapshot;
    final Widget body;
    if (snapshot == null) {
      body = Text(
        state?.loading == true
            ? 'Loading…'
            : state?.error?.message ?? 'Waiting for the first reading',
        style: t.bodySmall,
      );
    } else {
      body = switch (kind) {
        WidgetKind.hostAvailability => _Availability(host, state!, freshness),
        WidgetKind.cpu => _Cpu(snapshot),
        WidgetKind.memory => _Memory(snapshot),
        WidgetKind.storage => _Storage(snapshot, limit: 3),
        WidgetKind.network => _Network(snapshot),
        WidgetKind.containerHealth => ContainerSummaryView(snapshot),
        _ => const SizedBox.shrink(),
      };
    }
    return InkWell(
      onTap: () => unawaited(
        context.push(
          kind == WidgetKind.containerHealth
              ? '/host/${host.id}/containers'
              : '/host/${host.id}',
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (labelled && kind != WidgetKind.hostAvailability)
            Text(host.name, style: t.labelLarge),
          body,
          if (snapshot != null &&
              kind != WidgetKind.hostAvailability &&
              freshness != DataFreshness.live)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: FreshnessNote(freshness, state!),
            ),
        ],
      ),
    );
  }
}

class FreshnessNote extends ConsumerWidget {
  const FreshnessNote(this.freshness, this.state, {super.key});
  final DataFreshness freshness;
  final HostState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final now = ref.watch(clockProvider)();
    final at = state.fetchedAt;
    final age = at == null ? '' : ' · from ${formatAgo(now.difference(at))}';
    final color = switch (freshness) {
      DataFreshness.disconnected => theme.colorScheme.error,
      DataFreshness.stale => Colors.amber.shade700,
      _ => theme.colorScheme.onSurfaceVariant,
    };
    return Text(
      '${freshness.label}$age'
      '${state.fromCache ? ' (cached on this device)' : ''}',
      style: theme.textTheme.bodySmall?.copyWith(color: color),
    );
  }
}

class _Availability extends StatelessWidget {
  const _Availability(this.host, this.state, this.freshness);
  final MonitoredHost host;
  final HostState state;
  final DataFreshness freshness;

  @override
  Widget build(BuildContext context) {
    final snapshot = state.snapshot!;
    final online = state.error == null && !state.fromCache;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.circle,
              size: 12,
              color: online
                  ? Colors.green.shade600
                  : Theme.of(context).colorScheme.error,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${host.name} · ${online ? 'online' : state.error?.kind.label ?? 'not refreshed yet'}',
              ),
            ),
          ],
        ),
        MetricText(
          snapshot.host.uptimeSeconds,
          (v) => 'Up ${formatUptime(v! as int)}',
        ),
        FreshnessNote(freshness, state),
      ],
    );
  }
}

class _Cpu extends StatelessWidget {
  const _Cpu(this.s);
  final HostSnapshot s;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      MetricText(
        s.cpu.utilizationPercent,
        (v) => formatPercent(v! as double),
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      MetricText(s.cpu.cores, (v) => '$v cores'),
      MetricText(s.cpu.load, (v) {
        final l = v! as LoadAverage;
        return 'Load ${l.one.toStringAsFixed(2)} · '
            '${l.five.toStringAsFixed(2)} · ${l.fifteen.toStringAsFixed(2)}';
      }),
    ],
  );
}

class _Memory extends StatelessWidget {
  const _Memory(this.s);
  final HostSnapshot s;

  @override
  Widget build(BuildContext context) {
    final m = s.memory;
    final pct = m.utilizationPercent;
    final total = m.totalBytes.valueOrNull;
    final used = m.usedBytes.valueOrNull;
    final swapTotal = m.swapTotalBytes.valueOrNull;
    final swapUsed = m.swapUsedBytes.valueOrNull;
    final muted = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (pct != null && total != null && used != null) ...[
          Text(
            formatPercent(pct),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          LinearProgressIndicator(value: pct / 100),
          Text('${formatBytes(used)} of ${formatBytes(total)}'),
        ] else
          MetricText(m.usedBytes, (_) => ''),
        if (swapTotal == null || swapUsed == null)
          MetricText(m.swapTotalBytes, (_) => '')
        else if (swapTotal == 0)
          Text('No swap configured', style: muted)
        else
          Text(
            'Swap ${formatBytes(swapUsed)} of ${formatBytes(swapTotal)}',
            style: muted,
          ),
      ],
    );
  }
}

class _Storage extends StatelessWidget {
  const _Storage(this.s, {this.limit});
  final HostSnapshot s;
  final int? limit;

  @override
  Widget build(BuildContext context) {
    return switch (s.storage) {
      Measured(:final value) when value.isEmpty => const Text(
        'No data filesystems found',
      ),
      Measured(:final value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final m
              in ([...value]..sort(
                    (a, b) =>
                        b.utilizationPercent.compareTo(a.utilizationPercent),
                  ))
                  .take(limit ?? value.length))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${m.mountPoint} · ${formatPercent(m.utilizationPercent)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                  LinearProgressIndicator(value: m.utilizationPercent / 100),
                  Text(
                    '${formatBytes(m.availableBytes)} free of ${formatBytes(m.totalBytes)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          if (limit != null && value.length > limit!)
            Text(
              '+${value.length - limit!} more',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
      _ => MetricText(s.storage, (_) => ''),
    };
  }
}

class _Network extends StatelessWidget {
  const _Network(this.s);
  final HostSnapshot s;

  @override
  Widget build(BuildContext context) {
    final total = s.totalThroughput;
    final ifaces = s.network.valueOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (total != null) ...[
          Text('↓ ${formatRate(total.rx)}'),
          Text('↑ ${formatRate(total.tx)}'),
        ] else if (ifaces != null)
          Text(
            'Unavailable · throughput needs two readings',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          MetricText(s.network, (_) => ''),
        if (ifaces != null)
          Text(
            '${ifaces.where((i) => i.up.valueOrNull == true && i.name != 'lo').length} '
            'of ${ifaces.where((i) => i.name != 'lo').length} interfaces up',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

/// Full detail for one host.
class HostDetails extends StatelessWidget {
  const HostDetails(this.s, {super.key});
  final HostSnapshot s;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget section(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.titleMedium),
          const SizedBox(height: 4),
          ...children,
        ],
      ),
    );
    Widget row(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 120, child: Text(label, style: t.bodySmall)),
          Expanded(child: value),
        ],
      ),
    );
    String str(Object? v) => '$v';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        section('System', [
          row('Hostname', MetricText(s.host.hostname, str)),
          row('Operating system', MetricText(s.host.os, str)),
          row('Kernel', MetricText(s.host.kernel, str)),
          row(
            'Uptime',
            MetricText(s.host.uptimeSeconds, (v) => formatUptime(v! as int)),
          ),
          row(
            'Agent',
            Text('v${s.agentVersion} · every ${s.intervalSeconds} s'),
          ),
        ]),
        section('CPU', [
          _Cpu(s),
          row(
            'Temperature',
            MetricText(s.cpu.temperatureCelsius, (v) => '$v °C'),
          ),
        ]),
        section('Memory', [_Memory(s)]),
        section('Storage', [_Storage(s)]),
        section('Network', [
          _Network(s),
          if (s.network.valueOrNull case final ifaces?)
            for (final i in ifaces)
              row(
                i.name,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MetricText(i.up, (v) => v == true ? 'Up' : 'Down'),
                    if (i.rxBytesPerSecond.valueOrNull != null &&
                        i.txBytesPerSecond.valueOrNull != null)
                      Text(
                        '↓ ${formatRate(i.rxBytesPerSecond.valueOrNull!)} · '
                        '↑ ${formatRate(i.txBytesPerSecond.valueOrNull!)}',
                        style: t.bodySmall,
                      )
                    else
                      MetricText(i.rxBytesPerSecond, (_) => ''),
                  ],
                ),
              ),
        ]),
        section('Not collected yet', [
          row('GPU', MetricText(s.gpu, str)),
          row('Disk health (SMART)', MetricText(s.diskHealth, str)),
          row(
            'Network latency',
            const Text(
              'Unsupported · arrives with the connectivity manager (M6)',
            ),
          ),
        ]),
      ],
    );
  }
}

/// Container counts for a host, or why they are missing.
class ContainerSummaryView extends StatelessWidget {
  const ContainerSummaryView(this.s, {super.key});
  final HostSnapshot s;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall;
    return switch (s.containers) {
      Measured(:final value) => () {
        final c = ContainerCounts.of(value);
        final problems = c.unhealthy + c.restarting;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${c.running} / ${c.total} running',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              problems == 0
                  ? 'No unhealthy containers'
                  : '$problems unhealthy or restarting',
              style: problems == 0
                  ? null
                  : TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            Text('${c.stopped} stopped', style: muted),
          ],
        );
      }(),
      Unsupported(:final reason) => Text('Unsupported · $reason', style: muted),
      NotAvailable(:final reason) => Text(
        'Unavailable · $reason',
        style: muted,
      ),
    };
  }
}
