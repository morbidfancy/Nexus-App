import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/discovery.dart';
import '../../state/providers.dart';

/// Services found in the Traefik labels of containers seen by paired agents.
/// Suggestions only: nothing is added until the user taps Add, and nothing
/// is ever deployed or changed on the host.
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_refresh()));
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      await ref.read(hostMetricsProvider.notifier).refreshAll();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _add(List<DiscoveredService> items) async {
    await ref.read(configProvider.notifier).addDiscovered([
      for (final d in items) d.proposed,
    ]);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          items.length == 1
              ? 'Added ${items.single.proposed.displayName}'
              : 'Added ${items.length} services',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(configProvider).value;
    final found = ref.watch(discoveredServicesProvider);
    final fresh = found.where((d) => d.isNew).toList();
    final hasHosts = config?.hosts.isNotEmpty ?? false;
    final hint = Theme.of(context).hintColor;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Discover services'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _refreshing ? null : () => unawaited(_refresh()),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Read from the Traefik router rules of containers your paired '
            'agents report. Routes defined in Traefik files, not container '
            'labels, are not found. Nothing is added until you choose to.',
            style: TextStyle(color: hint),
          ),
          if (_refreshing) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          if (!hasHosts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.qr_code_scanner),
              title: const Text('Pair a monitoring agent first'),
              subtitle: const Text(
                'Discovery needs an agent with container access',
              ),
              onTap: () => context.go('/settings'),
            )
          else if (found.isEmpty && !_refreshing)
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.search_off),
              title: Text('No routed containers found'),
              subtitle: Text(
                'The agent needs container access and agent 0.3 or newer',
              ),
            ),
          if (fresh.length > 1)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: () => unawaited(_add(fresh)),
                icon: const Icon(Icons.playlist_add),
                label: Text('Add all ${fresh.length} new'),
              ),
            ),
          for (final d in found) _DiscoveredTile(d, onAdd: () => _add([d])),
        ],
      ),
    );
  }
}

class _DiscoveredTile extends StatelessWidget {
  const _DiscoveredTile(this.d, {required this.onAdd});
  final DiscoveredService d;
  final Future<void> Function() onAdd;

  @override
  Widget build(BuildContext context) {
    final what = d.integration?.name ?? 'Custom service';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(d.isNew ? Icons.travel_explore : Icons.check_circle),
      title: Text(d.routeHost),
      subtitle: Text(
        '$what · ${d.container.name} on ${d.monitoredHostName}'
        '${d.isNew ? '' : '\nAlready added as ${d.existing!.displayName}'}',
      ),
      isThreeLine: !d.isNew,
      trailing: d.isNew
          ? OutlinedButton(
              onPressed: () => unawaited(onAdd()),
              child: const Text('Add'),
            )
          : null,
    );
  }
}
