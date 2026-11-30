import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/integration.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';

class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({super.key});

  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  String _query = '';

  bool _matches(IntegrationDefinition d) {
    final q = _query.trim().toLowerCase();
    return q.isEmpty ||
        d.name.toLowerCase().contains(q) ||
        d.slug.contains(q) ||
        d.description.toLowerCase().contains(q);
  }

  Future<void> _add(IntegrationDefinition def) async {
    final instance = await ref
        .read(configProvider.notifier)
        .addIntegration(def);
    if (mounted) unawaited(context.push('/instance/${instance.id}'));
  }

  Future<void> _addCustom() async {
    final name = await showTextInputDialog(
      context,
      title: 'Add a custom service',
      label: 'Service name',
      actionLabel: 'Add',
    );
    if (name == null) return;
    final instance = await ref.read(configProvider.notifier).addCustom(name);
    if (!mounted) return;
    if (instance == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use a name with letters or digits')),
      );
    } else {
      unawaited(context.push('/instance/${instance.id}'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(registryProvider).byCategory();
    final added = ref.watch(configProvider).value?.instances ?? const [];
    final addedCount = <String, int>{};
    for (final i in added) {
      addedCount[i.integrationSlug] = (addedCount[i.integrationSlug] ?? 0) + 1;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Catalog')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addCustom,
        icon: const Icon(Icons.add),
        label: const Text('Custom service'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search services',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          for (final MapEntry(key: category, value: defs) in groups.entries)
            if (defs.any(_matches)) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  category.label,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              for (final def in defs.where(_matches))
                ListTile(
                  leading: Icon(integrationIcon(def.icon)),
                  title: Text(def.name),
                  subtitle: Text(
                    '${def.description} · ${def.type.label}'
                    '${addedCount[def.slug] != null ? ' · added ×${addedCount[def.slug]}' : ''}',
                  ),
                  trailing: IconButton(
                    tooltip: 'Add ${def.name}',
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: () => _add(def),
                  ),
                ),
            ],
        ],
      ),
    );
  }
}
