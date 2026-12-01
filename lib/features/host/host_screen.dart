import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/host_status.dart';
import '../../state/providers.dart';
import 'history_section.dart';
import 'host_widgets.dart';

/// Detailed system information for one monitored host.
class HostScreen extends ConsumerWidget {
  const HostScreen({required this.id, super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider).value;
    final host = config?.hosts.where((h) => h.id == id).firstOrNull;
    if (config == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (host == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This host no longer exists.')),
      );
    }
    final state = ref.watch(hostMetricsProvider)[host.id];
    final freshness = state == null
        ? null
        : hostFreshness(
            state,
            now: ref.watch(clockProvider)(),
            refreshInterval: config.dashboard.active.refreshInterval,
          );
    return Scaffold(
      appBar: AppBar(
        title: Text(host.name),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: state?.loading == true
                ? null
                : () => unawaited(
                    ref.read(hostMetricsProvider.notifier).refresh(host),
                  ),
            icon: state?.loading == true
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('${host.kind.label} · ${host.url}'),
          if (state != null && freshness != null)
            FreshnessNote(freshness, state),
          if (state?.error case final error?)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.cloud_off),
                title: Text(error.kind.label),
                subtitle: Text(error.message),
              ),
            ),
          if (state?.snapshot case final snapshot?) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.inventory_2_outlined),
              title: const Text('Containers'),
              subtitle: ContainerSummaryView(snapshot),
              onTap: () =>
                  unawaited(context.push('/host/${host.id}/containers')),
            ),
            HostDetails(snapshot),
            const SizedBox(height: 24),
            HistorySection(host.id),
          ] else
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text('No reading yet. Use Refresh.'),
            ),
        ],
      ),
    );
  }
}
