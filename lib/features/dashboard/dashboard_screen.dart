import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_config.dart';
import '../../domain/catalog.dart';
import '../../domain/service_instance.dart';
import '../../domain/url_resolver.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider);
    final checking = ref.watch(checkingProvider).isNotEmpty;
    final hasInstances = config.value?.instances.isNotEmpty ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [
          if (hasInstances)
            IconButton(
              tooltip: 'Check all services',
              onPressed: checking
                  ? null
                  : () => unawaited(
                      ref.read(healthChecksProvider.notifier).checkAll(),
                    ),
              icon: checking
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check),
            ),
        ],
      ),
      body: switch (config) {
        AsyncData(:final value) => _Body(value),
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
    final registry = ref.watch(registryProvider);
    final instances = config.instances;
    final favorites = instances.where((i) => i.favorite).toList();
    final recent = recentInstances(instances);
    final byCategory = <String, List<ServiceInstance>>{};
    for (final i in instances) {
      final cat = effectiveCategory(i, registry.lookup(i.integrationSlug));
      (byCategory[cat] ??= []).add(i);
    }
    final order = knownCategories(instances);
    final categories = byCategory.keys.toList()
      ..sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));

    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (config.url.baseDomain == null)
          const _Notice(
            'No base domain set. Generated service URLs need one: set it '
            'in Settings or import a profile.',
          ),
        if (instances.isEmpty)
          const _Notice(
            'No services yet. Add them from the Catalog tab. Adding a '
            'service only records it here; it never installs or exposes '
            'anything.',
          )
        else ...[
          if (favorites.isNotEmpty) ...[
            header('Favorites'),
            for (final i in favorites) _InstanceCard(i),
          ],
          if (recent.isNotEmpty) ...[
            header('Recently opened'),
            for (final i in recent) _InstanceCard(i),
          ],
          for (final cat in categories) ...[
            header(cat),
            for (final i in byCategory[cat]!) _InstanceCard(i),
          ],
        ],
        const SizedBox(height: 8),
        Text(
          'Host metrics and container health arrive with the monitoring '
          'milestone.',
          style: Theme.of(context).textTheme.bodySmall,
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

class _InstanceCard extends ConsumerWidget {
  const _InstanceCard(this.instance);
  final ServiceInstance instance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(configProvider).requireValue.url;
    final integration = ref
        .watch(registryProvider)
        .lookup(instance.integrationSlug);
    final resolution = ref
        .watch(resolverProvider)
        .resolve(
          instance,
          settings,
          const TraefikRoute(),
          integration: integration,
        );
    final checks = ref.watch(healthChecksProvider);
    return Card(
      child: ListTile(
        leading: Icon(integrationIcon(integration?.icon ?? 'apps')),
        title: Row(
          children: [
            Flexible(child: Text(instance.displayName)),
            if (instance.favorite) ...[
              const SizedBox(width: 6),
              const Icon(Icons.star, size: 16),
            ],
          ],
        ),
        subtitle: switch (resolution) {
          ResolvedUrl(:final uri) => Text(uri.toString()),
          NotResolvable(:final reason) => Text(reason),
        },
        trailing: switch (resolution) {
          final ResolvedUrl url => UrlStateChip(urlState(url, checks[url.uri])),
          NotResolvable() => null,
        },
        onTap: () => unawaited(context.push('/instance/${instance.id}')),
      ),
    );
  }
}
