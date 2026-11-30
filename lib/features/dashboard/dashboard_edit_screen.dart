import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/dashboard.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';

/// Show, hide, reorder and resize widgets; manage layouts and refresh.
class DashboardEditScreen extends ConsumerWidget {
  const DashboardEditScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(configProvider).value?.dashboard;
    if (prefs == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final layout = prefs.active;
    final controller = ref.read(configProvider.notifier);
    Future<void> save(DashboardPrefs p) => controller.setDashboard(p);
    Future<void> saveLayout(DashboardLayout l) => save(prefs.replace(l));

    return Scaffold(
      appBar: AppBar(title: const Text('Edit dashboard')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: layout.id,
                    items: [
                      for (final l in prefs.layouts)
                        DropdownMenuItem(value: l.id, child: Text(l.name)),
                    ],
                    onChanged: (id) {
                      if (id != null) save(prefs.select(id));
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'New layout (copy of this one)',
                  icon: const Icon(Icons.library_add_outlined),
                  onPressed: () async {
                    final name = await showTextInputDialog(
                      context,
                      title: 'New layout',
                      label: 'Name',
                      hint: 'Remote',
                      actionLabel: 'Create',
                    );
                    if (name != null) await save(prefs.duplicateActive(name));
                  },
                ),
                IconButton(
                  tooltip: 'Rename layout',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    final name = await showTextInputDialog(
                      context,
                      title: 'Rename layout',
                      label: 'Name',
                      hint: layout.name,
                      actionLabel: 'Rename',
                    );
                    if (name != null && name.trim().isNotEmpty) {
                      await saveLayout(layout.copyWith(name: name.trim()));
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Delete layout',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: prefs.layouts.length <= 1
                      ? null
                      : () => save(prefs.remove(layout.id)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                const Text('Refresh'),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<Duration?>(
                    isExpanded: true,
                    value: layout.refreshInterval,
                    items: [
                      for (final d in refreshIntervals)
                        DropdownMenuItem(
                          value: d,
                          child: Text(refreshLabel(d)),
                        ),
                    ],
                    onChanged: (d) => saveLayout(
                      layout.copyWith(
                        refreshInterval: d,
                        manualRefresh: d == null,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Auto-refresh runs only while the app is open. Drag to reorder.',
            ),
          ),
          Expanded(
            child: ReorderableListView(
              buildDefaultDragHandles: false,
              onReorderItem: (from, to) => saveLayout(layout.reorder(from, to)),
              children: [
                for (final (index, w) in layout.widgets.indexed)
                  ListTile(
                    key: ValueKey(w.kind),
                    leading: ReorderableDragStartListener(
                      index: index,
                      child: const Icon(Icons.drag_handle),
                    ),
                    title: Text(w.kind.label),
                    subtitle: Text(
                      w.kind.source.available
                          ? w.size.label
                          : '${w.size.label} · data arrives in '
                                '${w.kind.source.arrivesIn}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: w.size == WidgetSize.wide
                              ? 'Make ${w.kind.label} compact'
                              : 'Make ${w.kind.label} wide',
                          icon: Icon(
                            w.size == WidgetSize.wide
                                ? Icons.view_agenda_outlined
                                : Icons.grid_view,
                          ),
                          onPressed: () => saveLayout(
                            layout.updateWidget(
                              w.kind,
                              (c) => c.copyWith(
                                size: w.size == WidgetSize.wide
                                    ? WidgetSize.compact
                                    : WidgetSize.wide,
                              ),
                            ),
                          ),
                        ),
                        Switch(
                          value: w.visible,
                          onChanged: (v) => saveLayout(
                            layout.updateWidget(
                              w.kind,
                              (c) => c.copyWith(visible: v),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
