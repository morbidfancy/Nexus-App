import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/monitoring/agent_client.dart';

import 'package:pulse_metrics/pulse_metrics.dart';

import '../../core/net/url_validation.dart';
import '../../domain/monitored_host.dart';
import '../../domain/service_instance.dart';
import '../../state/providers.dart';
import 'pairing.dart';

/// Settings section listing monitoring agents.
class MonitoringSettings extends ConsumerWidget {
  const MonitoringSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hosts = ref.watch(configProvider).value?.hosts ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Monitoring', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Host metrics come from the Nexus Pulse agent, reached over a '
          'private network such as Tailscale. The agent is read-only; its '
          'token is kept in secure storage.',
        ),
        for (final h in hosts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.dns_outlined),
            title: Text(h.name),
            subtitle: Text(
              [
                '${h.kind.label} · ${h.url}',
                if (h.isPaired)
                  'paired · ${shortFingerprint(h.hostId ?? '')} · '
                      '${h.scopes.map((s) => s.name).join(', ')}'
                else
                  'static token',
              ].join('\n'),
            ),
            onTap: () => unawaited(context.push('/host/${h.id}')),
            trailing: IconButton(
              tooltip: 'Remove ${h.name}',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _confirmRemove(context, ref, h),
            ),
          ),
        const PairButtons(),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const AddHostDialog(),
            ),
            icon: const Icon(Icons.add),
            label: const Text('Add with a static token'),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmRemove(
    BuildContext context,
    WidgetRef ref,
    MonitoredHost host,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${host.name}?'),
        content: const Text(
          'Removes it from Nexus Pulse with its stored token and cached '
          'readings. A paired phone also asks the agent to revoke its '
          'token. The agent itself keeps running.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final revoked = await ref.read(configProvider.notifier).removeHost(host.id);
    ref.read(hostMetricsProvider.notifier).forget(host.id);
    if (host.isPaired && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            revoked
                ? 'Removed and revoked on the agent.'
                : 'Removed. The agent could not be reached to revoke this '
                      'phone; run "nexus-pulse-agent revoke ${host.deviceId}" '
                      'on the host.',
          ),
        ),
      );
    }
  }
}

/// Minimum token length, matching the agent's requirement.
const minAgentTokenLength = 32;

class AddHostDialog extends ConsumerStatefulWidget {
  const AddHostDialog({super.key});

  @override
  ConsumerState<AddHostDialog> createState() => _AddHostDialogState();
}

class _AddHostDialogState extends ConsumerState<AddHostDialog> {
  final _name = TextEditingController(text: 'Nexus');
  final _url = TextEditingController();
  final _token = TextEditingController();
  var _kind = NetworkKind.tailscale;
  final _errors = <String, String>{};
  String? _testResult;
  bool _testing = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  /// Validates input; returns the normalized URL or null.
  Uri? _validate() {
    _errors.clear();
    if (_name.text.trim().isEmpty) _errors['name'] = 'Enter a name';
    final normalized = normalizeServiceUrl(_url.text);
    final check = validateServiceUrl(
      normalized,
      mayBePublic: _kind == NetworkKind.customHttps,
    );
    Uri? uri;
    if (normalized.isEmpty) {
      _errors['url'] =
          'Enter the agent address, for example http://100.64.0.5:9465';
    } else if (check is UrlInvalid) {
      _errors['url'] = check.message;
    } else {
      uri = Uri.parse(normalized);
    }
    if (_token.text.trim().length < minAgentTokenLength) {
      _errors['token'] =
          'The agent token has at least $minAgentTokenLength characters';
    }
    setState(() {});
    return _errors.isEmpty ? uri : null;
  }

  Future<void> _test() async {
    final uri = _validate();
    if (uri == null) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final result = await fetchSnapshot(
      ref.read(httpClientProvider),
      uri,
      _token.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = switch (result) {
        AgentOk(:final snapshot) =>
          'Connected to ${snapshot.host.hostname.valueOrNull ?? 'the agent'} '
              '(agent v${snapshot.agentVersion})',
        AgentError(:final kind, :final message) => '${kind.label}: $message',
      };
    });
  }

  Future<void> _save() async {
    final uri = _validate();
    if (uri == null) return;
    final host = await ref
        .read(configProvider.notifier)
        .addHost(
          name: _name.text,
          kind: _kind,
          url: uri.toString(),
          token: _token.text.trim(),
        );
    unawaited(ref.read(hostMetricsProvider.notifier).refresh(host));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add monitoring agent'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: 'Name',
                errorText: _errors['name'],
              ),
            ),
            DropdownButton<NetworkKind>(
              value: _kind,
              isExpanded: true,
              items: [
                for (final k in NetworkKind.values)
                  DropdownMenuItem(value: k, child: Text(k.label)),
              ],
              onChanged: (k) => setState(() => _kind = k ?? _kind),
            ),
            if (_kind == NetworkKind.customHttps)
              Text(
                'Monitoring endpoints should not be public. Prefer Tailscale '
                'or another private network.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Agent address',
                hintText: 'http://100.64.0.5:9465',
                errorText: _errors['url'],
              ),
            ),
            TextField(
              controller: _token,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Agent token',
                errorText: _errors['token'],
              ),
            ),
            if (_testResult != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_testResult!),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _testing ? null : _test,
          child: Text(_testing ? 'Testing…' : 'Test'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
