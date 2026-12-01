import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import '../../core/format.dart';
import '../../domain/monitored_host.dart';
import '../../state/providers.dart';

/// Whether this phone may change a host's alert rules: paired with the
/// alerts permission, or using the operator's static token.
bool canManageAlerts(MonitoredHost host) =>
    host.deviceId == null || host.scopes.contains(Scope.alerts);

/// Alerts per monitored host. The agent evaluates the rules and sends the
/// notifications to ntfy, so they arrive even when this app is closed.
class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_refresh()));
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      await ref.read(alertsProvider.notifier).refreshAll();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hosts = ref.watch(configProvider).value?.hosts ?? const [];
    final alerts = ref.watch(alertsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Alerts'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : () => unawaited(_refresh()),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (hosts.isEmpty)
            const Text(
              'Pair a monitoring agent first. Alerts are evaluated by the '
              'agent and sent to your ntfy topic.',
            ),
          for (final host in hosts)
            _HostAlertsCard(host: host, alerts: alerts[host.id]),
        ],
      ),
    );
  }
}

class _HostAlertsCard extends ConsumerWidget {
  const _HostAlertsCard({required this.host, required this.alerts});
  final MonitoredHost host;
  final HostAlerts? alerts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final hint = TextStyle(color: theme.hintColor);
    final report = alerts?.report;
    final now = ref.read(clockProvider)();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(host.name, style: theme.textTheme.titleMedium),
            if (alerts?.error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(error.message, style: hint),
              ),
            if (report == null && alerts?.error == null)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Loading…'),
              ),
            if (report != null) ...[
              const SizedBox(height: 8),
              _Delivery(report),
              const SizedBox(height: 12),
              Text('Active', style: theme.textTheme.titleSmall),
              if (report.active.isEmpty)
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(Icons.check_circle_outline),
                  title: Text('No active alerts'),
                )
              else
                for (final a in report.active)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(
                      Icons.warning_amber,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(a.title),
                    subtitle: Text(
                      'Since ${formatAgo(now.difference(a.since))}',
                    ),
                  ),
              const SizedBox(height: 8),
              _RulesEditor(
                host: host,
                report: report,
                editable: report.rulesEditable && canManageAlerts(host),
              ),
              if (report.history.isNotEmpty) ...[
                const SizedBox(height: 8),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Recent (${report.history.length})',
                    style: theme.textTheme.titleSmall,
                  ),
                  children: [
                    for (final e in report.history.take(50))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(switch (e.kind) {
                          AlertEventKind.fired => Icons.warning_amber,
                          AlertEventKind.resolved => Icons.check_circle_outline,
                          AlertEventKind.suppressed =>
                            Icons.notifications_paused,
                          AlertEventKind.test => Icons.science_outlined,
                        }),
                        title: Text(e.title),
                        subtitle: Text(
                          '${formatAgo(now.difference(e.at))}'
                          '${switch (e.delivered) {
                            true => ' · sent',
                            false => ' · not delivered',
                            null => '',
                          }}',
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _Delivery extends StatelessWidget {
  const _Delivery(this.report);
  final AlertsReport report;

  @override
  Widget build(BuildContext context) {
    final error = report.lastDeliveryError;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          !report.deliveryConfigured
              ? Icons.notifications_off_outlined
              : error != null
              ? Icons.error_outline
              : Icons.notifications_active_outlined,
          size: 20,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            !report.deliveryConfigured
                ? 'Notifications are off. Set NEXUS_AGENT_NTFY_URL on the '
                      'agent to receive them through ntfy.'
                : error != null
                ? 'Last notification failed: $error'
                : 'Notifications go to the ntfy topic set on the agent.',
          ),
        ),
      ],
    );
  }
}

const _thresholds = [70, 75, 80, 85, 90, 95];
const _sustain = [0, 1, 5, 10, 15, 30];

class _RulesEditor extends ConsumerStatefulWidget {
  const _RulesEditor({
    required this.host,
    required this.report,
    required this.editable,
  });

  final MonitoredHost host;
  final AlertsReport report;
  final bool editable;

  @override
  ConsumerState<_RulesEditor> createState() => _RulesEditorState();
}

class _RulesEditorState extends ConsumerState<_RulesEditor> {
  late AlertRules _rules = widget.report.rules;
  late final _muted = TextEditingController(
    text: (widget.report.rules.mutedContainers.toList()..sort()).join(', '),
  );
  bool _busy = false;

  @override
  void dispose() {
    _muted.dispose();
    super.dispose();
  }

  AlertRules get _edited => _rules.copyWith(
    mutedContainers: {
      for (final m in _muted.text.split(','))
        if (m.trim().isNotEmpty) m.trim(),
    },
  );

  bool get _dirty =>
      _edited.toJson().toString() != widget.report.rules.toJson().toString();

  Future<void> _run(Future<String?> Function() action, String done) async {
    setState(() => _busy = true);
    final error = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(error ?? done)));
  }

  Widget _percent(String label, int? value, void Function(int?) set) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label),
        trailing: DropdownButton<int?>(
          value: value,
          items: [
            const DropdownMenuItem(child: Text('Off')),
            for (final t in {..._thresholds, ?value}.toList()..sort())
              DropdownMenuItem(value: t, child: Text('$t%')),
          ],
          onChanged: widget.editable ? (v) => setState(() => set(v)) : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = ref.read(alertsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Rules', style: theme.textTheme.titleSmall),
        if (!widget.editable)
          Text(
            widget.report.rulesEditable
                ? 'Read only: pair this phone with the alerts permission '
                      '(--scopes metrics,containers,alerts) to change them.'
                : 'Read only: the agent has no state directory to save them.',
            style: TextStyle(color: theme.hintColor),
          ),
        _percent(
          'Disk full',
          _rules.diskPercent,
          (v) => _rules = _rules.copyWith(diskPercent: v),
        ),
        _percent(
          'Memory used',
          _rules.memoryPercent,
          (v) => _rules = _rules.copyWith(memoryPercent: v),
        ),
        _percent(
          'Swap used',
          _rules.swapPercent,
          (v) => _rules = _rules.copyWith(swapPercent: v),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Must last'),
          subtitle: const Text('Before a threshold or unhealthy state alerts'),
          trailing: DropdownButton<int>(
            value: _rules.sustainMinutes,
            items: [
              for (final m in {
                ..._sustain,
                _rules.sustainMinutes,
              }.toList()..sort())
                DropdownMenuItem(
                  value: m,
                  child: Text(m == 0 ? 'At once' : '$m min'),
                ),
            ],
            onChanged: widget.editable
                ? (v) => setState(
                    () => _rules = _rules.copyWith(sustainMinutes: v),
                  )
                : null,
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Container stopped'),
          subtitle: const Text('Only containers seen running before'),
          value: _rules.containerStopped,
          onChanged: widget.editable
              ? (v) => setState(
                  () => _rules = _rules.copyWith(containerStopped: v),
                )
              : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Container unhealthy'),
          value: _rules.containerUnhealthy,
          onChanged: widget.editable
              ? (v) => setState(
                  () => _rules = _rules.copyWith(containerUnhealthy: v),
                )
              : null,
        ),
        TextField(
          controller: _muted,
          enabled: widget.editable,
          decoration: const InputDecoration(
            labelText: 'Muted containers',
            hintText: 'backup-job, watchtower',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        if (widget.editable)
          Wrap(
            spacing: 12,
            children: [
              FilledButton(
                onPressed: _busy || !_dirty
                    ? null
                    : () => _run(
                        () => controller.saveRules(widget.host.id, _edited),
                        'Rules saved on ${widget.host.name}',
                      ),
                child: const Text('Save rules'),
              ),
              if (widget.report.deliveryConfigured)
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => controller.sendTest(widget.host.id),
                          'Test sent. Check ntfy.',
                        ),
                  child: const Text('Send test'),
                ),
            ],
          ),
      ],
    );
  }
}
