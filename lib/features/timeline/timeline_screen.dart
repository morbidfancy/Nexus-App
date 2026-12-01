import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../state/providers.dart';
import '../../state/timeline.dart';

class TimelineScreen extends ConsumerStatefulWidget {
  const TimelineScreen({super.key});

  @override
  ConsumerState<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends ConsumerState<TimelineScreen> {
  var _problemsOnly = false;

  @override
  void initState() {
    super.initState();
    ref.read(timelineProvider.notifier).load();
  }

  @override
  Widget build(BuildContext context) {
    final events = ref
        .watch(timelineProvider)
        .where((e) => !_problemsOnly || e.kind.isProblem)
        .toList();
    final now = ref.watch(clockProvider)();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity'),
        actions: [
          IconButton(
            tooltip: 'Clear timeline',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Clear the activity timeline?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              );
              if (ok == true) await ref.read(timelineProvider.notifier).clear();
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('All'),
                selected: !_problemsOnly,
                onSelected: (_) => setState(() => _problemsOnly = false),
              ),
              ChoiceChip(
                label: const Text('Problems'),
                selected: _problemsOnly,
                onSelected: (_) => setState(() => _problemsOnly = true),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Recorded on this phone while Nexus Pulse checks services and '
            'hosts. Only changes are recorded; the latest 500 are kept.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (events.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('Nothing recorded yet.')),
            ),
          for (final e in events)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                e.kind.isProblem
                    ? Icons.error_outline
                    : Icons.check_circle_outline,
                color: e.kind.isProblem ? scheme.error : Colors.green.shade600,
              ),
              title: Text('${e.kind.label} · ${e.subject}'),
              subtitle: Text(
                [
                  formatAgo(now.difference(e.at)),
                  if (e.detail.isNotEmpty) e.detail,
                ].join(' · '),
              ),
            ),
        ],
      ),
    );
  }
}
