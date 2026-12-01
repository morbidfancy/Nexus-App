import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../domain/connectivity.dart';
import '../../domain/integration.dart';
import '../../domain/profile.dart';
import '../../state/providers.dart';

/// How services and hosts are reached under the active profile.
class ConnectivityScreen extends ConsumerWidget {
  const ConnectivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider).value;
    if (config == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final profile = config.profiles.active;
    final checks = ref.watch(healthChecksProvider);
    final checking = ref.watch(checkingProvider).isNotEmpty;
    final registry = ref.watch(registryProvider);
    final resolver = ref.watch(resolverProvider);
    final metrics = ref.watch(hostMetricsProvider);
    final t = Theme.of(context).textTheme;

    final stats = connectivityStats(
      instances: config.instances,
      settings: config.url,
      profile: profile,
      checks: checks,
      lookup: registry.lookup,
      resolver: resolver,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text('Connectivity · ${profile.name}'),
        actions: [
          IconButton(
            tooltip: 'Edit profiles',
            icon: const Icon(Icons.tune),
            onPressed: () => unawaited(context.push('/profiles')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: checking
                ? null
                : () => unawaited(
                    Future.wait([
                      ref.read(healthChecksProvider.notifier).checkAll(),
                      ref.read(hostMetricsProvider.notifier).refreshAll(),
                    ]),
                  ),
            icon: checking
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.network_check),
            label: const Text('Test connectivity'),
          ),
          const SizedBox(height: 4),
          Text(
            'Checks try each service’s addresses in the profile’s order and '
            'stop at the first that answers. No credentials are sent.',
            style: t.bodySmall,
          ),
          const SizedBox(height: 16),
          Text('Networks in this profile', style: t.titleMedium),
          if (stats.isEmpty)
            const Text(
              'This profile allows no connectivity. Edit it to add some.',
            ),
          for (final s in stats)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(connectivityLabel(s.connectivity)),
              subtitle: Text(
                s.endpoints == 0
                    ? 'No service has an address of this kind'
                    : '${s.endpoints} address${s.endpoints == 1 ? '' : 'es'} · '
                          '${s.checked == 0 ? 'not checked' : '${s.reachable} of ${s.checked} checked answered'}'
                          '${s.medianLatency == null ? '' : ' · median ${s.medianLatency!.inMilliseconds} ms'}',
              ),
            ),
          const SizedBox(height: 16),
          Text('Monitoring agents', style: t.titleMedium),
          if (config.hosts.isEmpty) const Text('None configured.'),
          for (final h in config.hosts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(h.name),
              subtitle: Text(
                !profile.allowsKind(h.kind)
                    ? '${h.kind.label} is not used in this profile, so the agent is not contacted'
                    : switch (metrics[h.id]) {
                        null => '${h.kind.label} · not contacted yet',
                        final s when s.error != null =>
                          '${h.kind.label} · ${s.error!.kind.label}: ${s.error!.message}',
                        final s =>
                          '${h.kind.label} · answered'
                              '${s.fetchedAt == null ? '' : ' ${formatAgo(ref.watch(clockProvider)().difference(s.fetchedAt!))}'}',
                      },
              ),
            ),
          const SizedBox(height: 16),
          Text('Services', style: t.titleMedium),
          for (final i in config.instances)
            () {
              final def = registry.lookup(i.integrationSlug);
              if (def?.type == IntegrationType.link) {
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(i.displayName),
                  subtitle: const Text('Link only; not checked'),
                );
              }
              final candidates = profileCandidates(
                i,
                config.url,
                profile,
                integration: def,
                resolver: resolver,
              );
              final choice = chooseEndpoint(i, candidates, checks);
              final latency = choice == null
                  ? null
                  : latencyOf(checks[choice.url.checkKey]?.result);
              final notes = <String>[
                if (choice == null) 'No address allowed in this profile',
                if (choice != null) choice.url.uri.toString(),
                if (choice != null && !choice.confirmed) 'not confirmed',
                if (choice?.isFallback ?? false) 'fallback',
                if (latency != null) '${latency.inMilliseconds} ms',
              ];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(i.displayName),
                subtitle: Text(notes.join(' · ')),
                trailing: choice?.usesPublicRoute ?? false
                    ? Tooltip(
                        message:
                            'Using the Traefik route although private '
                            'addresses exist',
                        child: Icon(Icons.public, color: Colors.amber.shade700),
                      )
                    : null,
                onTap: () => unawaited(context.push('/instance/${i.id}')),
              );
            }(),
        ],
      ),
    );
  }
}
