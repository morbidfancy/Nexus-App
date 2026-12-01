import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/diagnosis.dart';
import '../../state/diagnostics.dart';

/// Step-by-step reachability diagnostics with likely causes. Read-only:
/// suggestions are never applied automatically.
class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({this.instanceId, super.key});
  final String? instanceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(diagnosticsProvider);
    final running = report is AsyncLoading;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Diagnostics'),
        actions: [
          if (report case AsyncData(:final value))
            IconButton(
              tooltip: 'Copy report',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: value.toText()));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Report copied (no credentials included)'),
                    ),
                  );
                }
              },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: running
                ? null
                : () => unawaited(
                    ref
                        .read(diagnosticsProvider.notifier)
                        .run(onlyInstanceId: instanceId),
                  ),
            icon: running
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.troubleshoot),
            label: Text(
              instanceId == null ? 'Run diagnostics' : 'Diagnose this service',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Looks up each address, opens a connection and runs the usual '
            'check, without credentials. Nothing is changed.',
            style: t.bodySmall,
          ),
          switch (report) {
            null => const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text('Not run yet.'),
            ),
            AsyncError(:final error) => Text('Diagnostics failed: $error'),
            AsyncData(:final value) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 16),
                Text(
                  'This phone · ${value.profileName} profile',
                  style: t.titleMedium,
                ),
                for (final f in value.environment) _FindingTile(f),
                const SizedBox(height: 16),
                if (value.entries.isEmpty)
                  const Text('No addresses to test under this profile.'),
                for (final e in value.entries) _EntryTile(e),
              ],
            ),
            _ => const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
          },
        ],
      ),
    );
  }
}

IconData _icon(Verdict v) => switch (v) {
  Verdict.ok => Icons.check_circle_outline,
  Verdict.warning => Icons.warning_amber,
  Verdict.problem => Icons.error_outline,
};

Color _color(BuildContext context, Verdict v) => switch (v) {
  Verdict.ok => Colors.green.shade600,
  Verdict.warning => Colors.amber.shade700,
  Verdict.problem => Theme.of(context).colorScheme.error,
};

class _FindingTile extends StatelessWidget {
  const _FindingTile(this.f);
  final Finding f;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(_icon(f.verdict), color: _color(context, f.verdict)),
    title: Text(f.title),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Text(f.detail), for (final s in f.suggestions) Text('• $s')],
    ),
  );
}

class _EntryTile extends StatelessWidget {
  const _EntryTile(this.e);
  final DiagnosticEntry e;

  @override
  Widget build(BuildContext context) {
    final t = e.trace;
    final small = Theme.of(context).textTheme.bodySmall;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      leading: Icon(
        _icon(e.finding.verdict),
        color: _color(context, e.finding.verdict),
      ),
      title: Text('${e.subject} · ${e.path}'),
      subtitle: Text(e.finding.title),
      initiallyExpanded: e.finding.verdict == Verdict.problem,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      childrenPadding: const EdgeInsets.only(left: 40, bottom: 12),
      children: [
        SelectableText(
          '${e.uri}${e.connectTo == null ? '' : '\nconnect to ${e.connectTo}'}',
          style: small,
        ),
        Text(
          'DNS: ${t.dns.error ?? [for (final (i, a) in t.dns.addresses.take(3).indexed) '${a.address} (${t.dns.kinds[i].label})'].join(', ')}',
          style: small,
        ),
        if (t.tcp case final tcp?)
          Text(
            'Connect ${tcp.address}:${tcp.port}: '
            '${tcp.ok ? 'ok in ${tcp.latency?.inMilliseconds} ms' : tcp.error}',
            style: small,
          ),
        const SizedBox(height: 6),
        Text(e.finding.detail),
        for (final s in e.finding.suggestions) Text('• $s'),
      ],
    );
  }
}
