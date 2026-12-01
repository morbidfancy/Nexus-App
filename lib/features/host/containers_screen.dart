import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import '../../core/format.dart';
import '../../state/providers.dart';

enum ContainerFilter {
  all('All'),
  unhealthy('Unhealthy'),
  stopped('Stopped'),
  running('Running');

  const ContainerFilter(this.label);
  final String label;

  bool matches(ContainerInfo c) => switch (this) {
    all => true,
    unhealthy => c.isUnhealthy || c.isRestarting,
    stopped => c.isStopped,
    running => c.isRunning,
  };

  static ContainerFilter fromName(String? name) =>
      values.where((f) => f.name == name).firstOrNull ?? all;
}

/// Read-only container list for one host. There are no start, stop or
/// restart actions: container management is a separate, authorized feature.
class ContainersScreen extends ConsumerStatefulWidget {
  const ContainersScreen({required this.hostId, this.initialFilter, super.key});
  final String hostId;
  final String? initialFilter;

  @override
  ConsumerState<ContainersScreen> createState() => _ContainersScreenState();
}

class _ContainersScreenState extends ConsumerState<ContainersScreen> {
  late var _filter = ContainerFilter.fromName(widget.initialFilter);

  @override
  Widget build(BuildContext context) {
    final host = ref
        .watch(configProvider)
        .value
        ?.hosts
        .where((h) => h.id == widget.hostId)
        .firstOrNull;
    final snapshot = ref.watch(hostMetricsProvider)[widget.hostId]?.snapshot;
    return Scaffold(
      appBar: AppBar(
        title: Text('Containers · ${host?.name ?? widget.hostId}'),
      ),
      body: switch (snapshot?.containers) {
        null => const Center(child: Text('No reading from this host yet.')),
        Measured(:final value) => _list(context, value),
        Unsupported(:final reason) || NotAvailable(:final reason) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Container data unavailable: $reason'),
          ),
        ),
      },
    );
  }

  Widget _list(BuildContext context, List<ContainerInfo> all) {
    final counts = ContainerCounts.of(all);
    final shown = all.where(_filter.matches).toList()
      ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(
          '${counts.total} containers · ${counts.running} running · '
          '${counts.stopped} stopped · ${counts.unhealthy} unhealthy',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final f in ContainerFilter.values)
              ChoiceChip(
                label: Text(f.label),
                selected: _filter == f,
                onSelected: (_) => setState(() => _filter = f),
              ),
          ],
        ),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('No containers match')),
          ),
        for (final c in shown)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.circle,
              size: 12,
              color: c.isUnhealthy || c.isRestarting
                  ? Theme.of(context).colorScheme.error
                  : c.isRunning
                  ? Colors.green.shade600
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            title: Text(c.name),
            subtitle: Text(
              [
                c.status,
                if (c.composeProject != null) 'project ${c.composeProject}',
                if (c.cpuPercent.valueOrNull case final cpu?)
                  'CPU ${formatPercent(cpu)}',
                if (c.memoryBytes.valueOrNull case final mem?)
                  'RAM ${formatBytes(mem)}',
              ].join(' · '),
              style: t.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        Text(
          'Restart counts are not shown: they need container inspect, which '
          'the read-only metrics proxy does not allow.',
          style: t.bodySmall,
        ),
      ],
    );
  }

  /// Problems first.
  static int _rank(ContainerInfo c) => c.isUnhealthy || c.isRestarting
      ? 0
      : c.isStopped
      ? 1
      : 2;
}
