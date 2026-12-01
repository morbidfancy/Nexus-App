import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/config_transfer.dart';
import '../../data/profile_import.dart';
import '../../domain/slug.dart';
import '../../domain/url_settings.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';
import 'monitoring_settings.dart';
import 'security_settings.dart';
import 'traefik_addresses.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          IconButton(
            tooltip: 'Command Center',
            icon: const Icon(Icons.search),
            onPressed: () => unawaited(context.push('/command')),
          ),
        ],
      ),
      body: switch (config) {
        AsyncData(:final value) => _SettingsForm(value.url),
        AsyncError(:final error) => Center(child: Text('$error')),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _SettingsForm extends ConsumerStatefulWidget {
  const _SettingsForm(this.settings);
  final UrlSettings settings;

  @override
  ConsumerState<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<_SettingsForm> {
  late final _domain = TextEditingController(text: widget.settings.baseDomain);
  late final _path = TextEditingController(text: widget.settings.defaultPath);
  late String _protocol = widget.settings.protocol;
  String? _domainError;
  String? _pathError;

  @override
  void didUpdateWidget(_SettingsForm old) {
    super.didUpdateWidget(old);
    if (old.settings.baseDomain != widget.settings.baseDomain) {
      _domain.text = widget.settings.baseDomain ?? '';
    }
    if (old.settings.defaultPath != widget.settings.defaultPath) {
      _path.text = widget.settings.defaultPath;
    }
    _protocol = widget.settings.protocol;
  }

  @override
  void dispose() {
    _domain.dispose();
    _path.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final domain = _domain.text.trim().toLowerCase();
    final path = _path.text.trim().isEmpty ? '/' : _path.text.trim();
    setState(() {
      _domainError = domain.isEmpty || isValidDomain(domain)
          ? null
          : 'Use a domain such as example.com';
      _pathError = path.startsWith('/') ? null : 'Start the path with /';
    });
    if (_domainError != null || _pathError != null) return;
    await ref
        .read(configProvider.notifier)
        .setUrlSettings(
          widget.settings.copyWith(
            baseDomain: domain.isEmpty ? null : domain,
            clearBaseDomain: domain.isEmpty,
            protocol: _protocol,
            defaultPath: path,
          ),
        );
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Saved')));
    }
  }

  Future<void> _import() async {
    final source = await showTextInputDialog(
      context,
      title: 'Import profile',
      hint: 'Paste a nexus-pulse-profile JSON document',
      actionLabel: 'Import',
      maxLines: 8,
    );
    if (source == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(configProvider.notifier).importProfile(source);
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Profile imported. Settings on individual services were kept.',
          ),
        ),
      );
    } on ProfileImportError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Not imported: $e')));
    }
  }

  Future<void> _export() async {
    final json = await ref.read(configProvider.notifier).exportJson();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Export configuration'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Contains services and URL settings. API keys and passwords '
                'are never included.',
              ),
              const SizedBox(height: 12),
              SelectableText(
                json,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: json));
              if (context.mounted) Navigator.pop(context);
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy'),
          ),
        ],
      ),
    );
  }

  Future<void> _importConfig() async {
    final source = await showTextInputDialog(
      context,
      title: 'Import configuration',
      hint: 'Paste a nexus-pulse-config export',
      actionLabel: 'Import',
      maxLines: 8,
    );
    if (source == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await ref.read(configProvider.notifier).importJson(source);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Import finished'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(result.summary),
                const SizedBox(height: 8),
                const Text('Existing services and settings were not changed.'),
                for (final skip in result.skipped)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Skipped ${skip.instance.displayName}: ${skip.reason}',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } on ConfigImportError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Not imported: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final overrides = widget.settings.subdomainOverrides;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Service URLs', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Generated URLs follow https://{service}.{base domain}. Generating a '
          'URL never creates a Traefik route or DNS record, and a generated '
          'URL is not shown as verified until it has been checked.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _domain,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'Base domain',
            hintText: 'example.com',
            errorText: _domainError,
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'https', label: Text('https')),
            ButtonSegment(value: 'http', label: Text('http')),
          ],
          selected: {_protocol},
          onSelectionChanged: (s) => setState(() => _protocol = s.single),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _path,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'Default path',
            errorText: _pathError,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            FilledButton(onPressed: _save, child: const Text('Save')),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: _import,
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('Import profile'),
            ),
          ],
        ),
        if (overrides.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(
            'Subdomain overrides from profile',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final e in overrides.entries)
            ListTile(dense: true, title: Text(e.key), trailing: Text(e.value)),
        ],
        const SizedBox(height: 24),
        TraefikAddressesSection(widget.settings),
        const SizedBox(height: 24),
        Text('Connectivity', style: Theme.of(context).textTheme.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.swap_horiz),
          title: const Text('Profiles'),
          subtitle: const Text(
            'Home, Remote and your own: order, visibility, layout',
          ),
          onTap: () => unawaited(context.push('/profiles')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.network_check),
          title: const Text('Connectivity status'),
          subtitle: const Text('Reachability and latency per network'),
          onTap: () => unawaited(context.push('/connectivity')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.troubleshoot),
          title: const Text('Diagnostics'),
          subtitle: const Text(
            'Why something is unreachable, step by step (VPN and unbraid aware)',
          ),
          onTap: () => unawaited(context.push('/diagnostics')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('Alerts'),
          subtitle: const Text(
            'Evaluated by the agent, delivered through your ntfy topic',
          ),
          onTap: () => unawaited(context.push('/alerts')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.history),
          title: const Text('Activity'),
          subtitle: const Text(
            'Outages, recoveries, container problems, changes',
          ),
          onTap: () => unawaited(context.push('/timeline')),
        ),
        const SizedBox(height: 24),
        const MonitoringSettings(),
        const SizedBox(height: 24),
        const SecuritySettings(),
        const SizedBox(height: 24),
        Text('Backup', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Export copies your services and URL settings, without secrets. '
          'Import merges an export: duplicates are skipped and nothing you '
          'already configured is overwritten.',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          children: [
            OutlinedButton.icon(
              onPressed: _export,
              icon: const Icon(Icons.upload_outlined),
              label: const Text('Export'),
            ),
            OutlinedButton.icon(
              onPressed: _importConfig,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Import configuration'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text('Safety', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Nexus Pulse is read-only: it sends GET and HEAD requests, plus a '
          'few calls to its own monitoring agent (pairing, alert rules, a '
          'test notification), and never changes your infrastructure. '
          'Checks are sent without credentials.',
        ),
      ],
    );
  }
}
