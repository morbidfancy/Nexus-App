import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/catalog.dart';
import '../../domain/integration.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';

class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({this.initialQuery = '', super.key});

  /// Pre-filled search, for example from the Command Center.
  final String initialQuery;

  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  late CatalogFilter _filter = CatalogFilter(query: widget.initialQuery);
  late final _search = TextEditingController(text: widget.initialQuery);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _add(IntegrationDefinition def, int alreadyAdded) async {
    if (alreadyAdded > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${def.name} is already added'),
          content: Text(
            'You have $alreadyAdded ${def.name} '
            'service${alreadyAdded == 1 ? '' : 's'}. Add another instance, '
            'for example for a second server?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add another'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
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
      appBar: AppBar(
        title: const Text('Catalog'),
        actions: [
          IconButton(
            tooltip: 'Discover from agent',
            icon: const Icon(Icons.travel_explore),
            onPressed: () => unawaited(context.push('/discover')),
          ),
          IconButton(
            tooltip: 'Command Center',
            icon: const Icon(Icons.manage_search),
            onPressed: () => unawaited(context.push('/command')),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addCustom,
        icon: const Icon(Icons.add),
        label: const Text('Custom service'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search services',
              ),
              onChanged: (v) =>
                  setState(() => _filter = _filter.copyWith(query: v)),
            ),
          ),
          _FilterChips(
            filter: _filter,
            onChanged: (f) => setState(() => _filter = f),
          ),
          if (_filter.isActive &&
              !groups.values
                  .expand((d) => d)
                  .any(
                    (d) =>
                        _filter.matches(d, addedCount: addedCount[d.slug] ?? 0),
                  ))
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('No services match these filters')),
            ),
          for (final MapEntry(key: category, value: defs) in groups.entries)
            if (defs.any(
              (d) => _filter.matches(d, addedCount: addedCount[d.slug] ?? 0),
            )) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  category.label,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              for (final def in defs.where(
                (d) => _filter.matches(d, addedCount: addedCount[d.slug] ?? 0),
              ))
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
                    onPressed: () => _add(def, addedCount[def.slug] ?? 0),
                  ),
                ),
            ],
        ],
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.filter, required this.onChanged});
  final CatalogFilter filter;
  final ValueChanged<CatalogFilter> onChanged;

  Set<T> _toggle<T>(Set<T> set, T value) =>
      set.contains(value) ? ({...set}..remove(value)) : {...set, value};

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          FilterChip(
            label: const Text('Added'),
            selected: filter.onlyAdded,
            onSelected: (v) => onChanged(filter.copyWith(onlyAdded: v)),
          ),
          for (final t in IntegrationType.values)
            FilterChip(
              label: Text(t.label),
              selected: filter.types.contains(t),
              onSelected: (_) =>
                  onChanged(filter.copyWith(types: _toggle(filter.types, t))),
            ),
          for (final c in IntegrationCategory.values)
            FilterChip(
              label: Text(c.label),
              selected: filter.categories.contains(c),
              onSelected: (_) => onChanged(
                filter.copyWith(categories: _toggle(filter.categories, c)),
              ),
            ),
        ],
      ),
    );
  }
}
