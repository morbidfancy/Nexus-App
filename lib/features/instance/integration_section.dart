import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../domain/service_instance.dart';
import '../../integrations/adapter.dart';
import '../../integrations/adapters.dart';
import '../../state/providers.dart';

/// API status for one instance, with its credentials.
class IntegrationSection extends ConsumerStatefulWidget {
  const IntegrationSection(this.instance, {super.key});
  final ServiceInstance instance;

  @override
  ConsumerState<IntegrationSection> createState() => _IntegrationSectionState();
}

class _IntegrationSectionState extends ConsumerState<IntegrationSection> {
  final _controllers = <String, TextEditingController>{};
  Set<String> _stored = const {};

  IntegrationAdapter? get _adapter =>
      adapterFor(widget.instance.integrationSlug);

  @override
  void initState() {
    super.initState();
    for (final f in _adapter?.credentials ?? const <CredentialField>[]) {
      _controllers[f.name] = TextEditingController();
    }
    unawaited(_loadStored());
  }

  Future<void> _loadStored() async {
    final names = await ref
        .read(integrationReportsProvider.notifier)
        .storedCredentialNames(widget.instance);
    if (mounted) setState(() => _stored = names);
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    await ref.read(integrationReportsProvider.notifier).saveCredentials(
      widget.instance.id,
      {for (final e in _controllers.entries) e.key: e.value.text.trim()},
    );
    for (final c in _controllers.values) {
      c.clear();
    }
    await _loadStored();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Credentials saved to secure storage')),
      );
    }
  }

  Future<void> _forget() async {
    await ref
        .read(integrationReportsProvider.notifier)
        .clearCredentials(widget.instance.id);
    await _loadStored();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final adapter = _adapter;
    if (adapter == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Integration', style: t.titleMedium),
          const SizedBox(height: 4),
          const Text(
            'Reachability only: there is no API integration for this service '
            'yet. Use Check above to see whether it answers.',
          ),
        ],
      );
    }
    final run = ref.watch(integrationReportsProvider)[widget.instance.id];
    final loading = ref
        .watch(integrationLoadingProvider)
        .contains(widget.instance.id);
    final now = ref.watch(clockProvider)();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Integration', style: t.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Read-only API status. Not yet verified against your deployment: '
          'endpoints follow the service’s public documentation.',
          style: t.bodySmall,
        ),
        for (final f in adapter.credentials)
          TextField(
            controller: _controllers[f.name],
            obscureText: f.secret,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: f.label,
              hintText: _stored.contains(f.name)
                  ? 'Saved · enter to replace'
                  : null,
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            if (adapter.credentials.isNotEmpty)
              OutlinedButton(
                onPressed: _save,
                child: const Text('Save credentials'),
              ),
            if (_stored.isNotEmpty)
              TextButton(
                onPressed: _forget,
                child: const Text('Forget credentials'),
              ),
            FilledButton.icon(
              onPressed: loading
                  ? null
                  : () => unawaited(
                      ref
                          .read(integrationReportsProvider.notifier)
                          .fetch(widget.instance),
                    ),
              icon: loading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync),
              label: const Text('Fetch status'),
            ),
          ],
        ),
        if (run != null) ...[
          const SizedBox(height: 8),
          Text(
            [
              if (run.endpoint != null) 'via ${run.endpoint}',
              formatAgo(now.difference(run.at)),
              if (run.report case ReportOk(:final version?)) 'v$version',
            ].join(' · '),
            style: t.bodySmall,
          ),
          switch (run.report) {
            ReportOk(:final items) => Column(
              children: [for (final i in items) _ItemTile(i)],
            ),
            ReportError(:final kind, :final message) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.error_outline,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(kind.label),
              subtitle: Text(message),
            ),
          },
        ],
      ],
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile(this.item);
  final StatusItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color) = switch (item.severity) {
      Severity.ok => (Icons.check_circle_outline, Colors.green.shade600),
      Severity.info => (Icons.info_outline, scheme.onSurfaceVariant),
      Severity.warning => (Icons.warning_amber, Colors.amber.shade700),
      Severity.error => (Icons.error_outline, scheme.error),
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(item.label),
      subtitle: Text(item.value),
    );
  }
}
