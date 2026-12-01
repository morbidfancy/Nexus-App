import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/health/probe.dart';
import '../../core/net/url_validation.dart';
import '../../domain/catalog.dart';
import '../../domain/integration.dart';
import '../../domain/service_instance.dart';
import '../../domain/slug.dart';
import '../../domain/url_resolver.dart';
import '../../domain/url_settings.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';
import 'integration_section.dart';

class InstanceScreen extends ConsumerWidget {
  const InstanceScreen({required this.id, super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider).value;
    final instance = config?.instances.where((i) => i.id == id).firstOrNull;
    if (config == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (instance == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This service no longer exists.')),
      );
    }
    final integration = ref
        .watch(registryProvider)
        .lookup(instance.integrationSlug);
    return Scaffold(
      appBar: AppBar(
        title: Text(instance.displayName),
        actions: [
          IconButton(
            tooltip: 'Diagnose',
            icon: const Icon(Icons.troubleshoot),
            onPressed: () =>
                unawaited(context.push('/diagnostics?service=${instance.id}')),
          ),
          IconButton(
            tooltip: instance.favorite ? 'Remove favorite' : 'Add favorite',
            icon: Icon(instance.favorite ? Icons.star : Icons.star_border),
            onPressed: () => ref
                .read(configProvider.notifier)
                .updateInstance(
                  instance.copyWith(favorite: !instance.favorite),
                ),
          ),
          IconButton(
            tooltip: 'Remove from Nexus Pulse',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _confirmRemove(context, ref, instance),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (integration != null) ...[
            Text(integration.description),
            const SizedBox(height: 4),
            IntegrationTypeChip(integration.type),
          ] else
            const Text('Custom service · reachability only'),
          for (final d in findDuplicates(
            instance,
            config.instances.where((i) => i.id != instance.id),
            config.url,
            resolver: ref.watch(resolverProvider),
          ))
            Card(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              child: ListTile(
                leading: const Icon(Icons.content_copy_outlined),
                title: Text('Possible duplicate of ${d.other.displayName}'),
                subtitle: Text(d.reason),
              ),
            ),
          const SizedBox(height: 16),
          Text('Addresses', style: Theme.of(context).textTheme.titleMedium),
          for (final c in _connectivities(instance, config.url))
            _AddressRow(instance: instance, connectivity: c),
          const Divider(height: 32),
          IntegrationSection(
            instance,
            key: ValueKey('integration-${instance.id}'),
          ),
          const Divider(height: 32),
          _ConfigForm(instance),
        ],
      ),
    );
  }

  List<Connectivity> _connectivities(
    ServiceInstance i,
    UrlSettings settings,
  ) => [
    const TraefikRoute(),
    for (final kind in NetworkKind.values)
      if (settings.traefikAddresses.containsKey(kind.name)) TraefikVia(kind),
    if (i.direct != null) const DirectConnection(),
    for (final kind in NetworkKind.values)
      if (i.privateEndpoints.any((e) => e.kind == kind))
        PrivateConnection(kind),
  ];

  Future<void> _confirmRemove(
    BuildContext context,
    WidgetRef ref,
    ServiceInstance instance,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${instance.displayName}?'),
        content: const Text(
          'This only removes it from Nexus Pulse. The service itself is not '
          'touched.',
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
    if (ok != true || !context.mounted) return;
    await ref.read(configProvider.notifier).removeInstance(instance.id);
    if (context.mounted) context.pop();
  }
}

String _connectivityLabel(Connectivity c) => switch (c) {
  TraefikRoute() => 'Traefik route',
  TraefikVia(:final kind) => 'Traefik over ${kind.label}',
  DirectConnection() => 'Direct IP and port',
  PrivateConnection(:final kind) => kind.label,
};

class _AddressRow extends ConsumerWidget {
  const _AddressRow({required this.instance, required this.connectivity});
  final ServiceInstance instance;
  final Connectivity connectivity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(configProvider).requireValue.url;
    final integration = ref
        .watch(registryProvider)
        .lookup(instance.integrationSlug);
    final resolution = ref
        .watch(resolverProvider)
        .resolve(instance, settings, connectivity, integration: integration);
    final checks = ref.watch(healthChecksProvider);
    final checking = ref.watch(checkingProvider);
    final label = _connectivityLabel(connectivity);

    return switch (resolution) {
      NotResolvable(:final reason) => ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(reason),
      ),
      final ResolvedUrl url => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                UrlStateChip(urlState(url, checks[url.checkKey]?.result)),
              ],
            ),
            SelectableText(url.uri.toString()),
            if (checks[url.checkKey]?.result case final result?)
              Text(
                describeHealth(result),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () => openExternally(context, url.uri),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open'),
                ),
                if (integration?.type != IntegrationType.link)
                  TextButton.icon(
                    onPressed: checking.contains(url.checkKey)
                        ? null
                        : () => unawaited(
                            ref
                                .read(healthChecksProvider.notifier)
                                .check(
                                  url,
                                  integration?.healthCheck ?? const ProbeSpec(),
                                ),
                          ),
                    icon: checking.contains(url.checkKey)
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.network_check),
                    label: const Text('Check'),
                  ),
              ],
            ),
          ],
        ),
      ),
    };
  }
}

class _ConfigForm extends ConsumerStatefulWidget {
  const _ConfigForm(this.instance);
  final ServiceInstance instance;

  @override
  ConsumerState<_ConfigForm> createState() => _ConfigFormState();
}

class _ConfigFormState extends ConsumerState<_ConfigForm> {
  late final _name = TextEditingController(text: widget.instance.displayName);
  late final _category = TextEditingController(text: widget.instance.category);
  late final _override = TextEditingController(
    text: widget.instance.urlOverride,
  );
  late final _customDomain = TextEditingController(
    text: widget.instance.customDomain,
  );
  late final _subdomain = TextEditingController(
    text: widget.instance.subdomain,
  );
  late final _path = TextEditingController(text: widget.instance.path);
  late final _directHost = TextEditingController(
    text: widget.instance.direct?.host,
  );
  late final _directPort = TextEditingController(
    text: widget.instance.direct?.port.toString(),
  );
  late String _directScheme = widget.instance.direct?.scheme ?? 'http';
  late List<PrivateEndpoint> _endpoints = [...widget.instance.privateEndpoints];
  final _errors = <String, String>{};
  String? _overrideWarning;

  @override
  void dispose() {
    for (final c in [
      _name,
      _category,
      _override,
      _customDomain,
      _subdomain,
      _path,
      _directHost,
      _directPort,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _opt(TextEditingController c) {
    final v = c.text.trim();
    return v.isEmpty ? null : v;
  }

  Future<void> _save() async {
    _errors.clear();
    _overrideWarning = null;
    final override = _opt(_override);
    final customDomain = _opt(_customDomain)?.toLowerCase();
    final subdomain = _opt(_subdomain)?.toLowerCase();
    final path = _opt(_path);
    final host = _opt(_directHost);
    final portText = _opt(_directPort);

    if (override != null) {
      switch (validateServiceUrl(override, mayBePublic: true)) {
        case UrlInvalid(:final message):
          _errors['override'] = message;
        case UrlWarning(:final message):
          _overrideWarning = message;
        case UrlOk():
          break;
      }
    }
    if (customDomain != null && !isValidDomain(customDomain)) {
      _errors['customDomain'] = 'Use a domain such as example.net';
    }
    if (subdomain != null && !isValidSubdomain(subdomain)) {
      _errors['subdomain'] = 'Lowercase letters, digits and hyphens only';
    }
    if (path != null && !path.startsWith('/')) {
      _errors['path'] = 'Start the path with /';
    }
    DirectAddress? direct;
    if (host != null || portText != null) {
      final port = int.tryParse(portText ?? '');
      if (host == null) _errors['directHost'] = 'Enter an IP or hostname';
      if (port == null || port < 1 || port > 65535) {
        _errors['directPort'] = 'Port 1–65535';
      }
      if (host != null && port != null && !_errors.containsKey('directPort')) {
        direct = DirectAddress(host: host, port: port, scheme: _directScheme);
      }
    }
    setState(() {});
    if (_errors.isNotEmpty) return;

    await ref
        .read(configProvider.notifier)
        .updateInstance(
          widget.instance.copyWith(
            displayName: _opt(_name) ?? widget.instance.displayName,
            category: _customCategory(),
            urlOverride: override,
            customDomain: customDomain,
            subdomain: subdomain,
            path: path,
            direct: direct,
            privateEndpoints: _endpoints,
          ),
        );
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_overrideWarning ?? 'Saved')));
    }
  }

  /// A category equal to the integration's own is not stored as custom.
  String? _customCategory() {
    final value = _opt(_category);
    final builtIn = ref
        .read(registryProvider)
        .lookup(widget.instance.integrationSlug)
        ?.category
        .label;
    return value == builtIn ? null : value;
  }

  Future<void> _addEndpoint() async {
    final result = await showDialog<PrivateEndpoint>(
      context: context,
      builder: (_) => _EndpointDialog(existing: _endpoints),
    );
    if (result != null) setState(() => _endpoints = [..._endpoints, result]);
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String label, String key, [String? hint]) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          errorText: _errors[key],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Configure', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'The Traefik route uses, in order: the URL override, then the custom '
          'domain, then {subdomain or slug}.{base domain}. Leave fields empty '
          'to use the defaults. Slug: ${widget.instance.slug}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(controller: _name, decoration: deco('Display name', 'name')),
        TextField(
          controller: _category,
          decoration: deco(
            'Category',
            'category',
            effectiveCategory(
              widget.instance,
              ref
                  .read(registryProvider)
                  .lookup(widget.instance.integrationSlug),
            ),
          ),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final c in knownCategories(
              ref.read(configProvider).value?.instances ?? const [],
            ))
              ActionChip(
                label: Text(c),
                onPressed: () => setState(() => _category.text = c),
              ),
          ],
        ),
        TextField(
          controller: _override,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: deco(
            '1. URL override',
            'override',
            'https://service.example.org/path',
          ),
        ),
        TextField(
          controller: _customDomain,
          autocorrect: false,
          decoration: deco('2. Custom domain', 'customDomain', 'example.net'),
        ),
        TextField(
          controller: _subdomain,
          autocorrect: false,
          decoration: deco('Subdomain', 'subdomain', widget.instance.slug),
        ),
        TextField(
          controller: _path,
          autocorrect: false,
          decoration: deco('4. Path', 'path', '/'),
        ),
        const SizedBox(height: 16),
        Text(
          '5. Direct IP and port (used only when selected)',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        Row(
          children: [
            DropdownButton<String>(
              value: _directScheme,
              items: const [
                DropdownMenuItem(value: 'http', child: Text('http')),
                DropdownMenuItem(value: 'https', child: Text('https')),
              ],
              onChanged: (v) => setState(() => _directScheme = v ?? 'http'),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: TextField(
                controller: _directHost,
                autocorrect: false,
                decoration: deco('Host', 'directHost', '192.168.1.10'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _directPort,
                keyboardType: TextInputType.number,
                decoration: deco('Port', 'directPort'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          '6. Private endpoints',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        for (final e in _endpoints)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(e.url),
            subtitle: Text('${e.kind.label} · priority ${e.priority}'),
            trailing: IconButton(
              tooltip: 'Remove endpoint',
              icon: const Icon(Icons.close),
              onPressed: () => setState(
                () => _endpoints = _endpoints.where((x) => x != e).toList(),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _addEndpoint,
            icon: const Icon(Icons.add),
            label: const Text('Add endpoint'),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

class _EndpointDialog extends StatefulWidget {
  const _EndpointDialog({required this.existing});
  final List<PrivateEndpoint> existing;

  @override
  State<_EndpointDialog> createState() => _EndpointDialogState();
}

class _EndpointDialogState extends State<_EndpointDialog> {
  final _url = TextEditingController();
  var _kind = NetworkKind.tailscale;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    final normalized = normalizeServiceUrl(_url.text);
    final check = validateServiceUrl(
      normalized,
      mayBePublic: _kind == NetworkKind.customHttps,
    );
    if (normalized.isEmpty || check is UrlInvalid) {
      setState(
        () => _error = check is UrlInvalid ? check.message : 'Enter a URL',
      );
      return;
    }
    Navigator.pop(
      context,
      PrivateEndpoint(
        kind: _kind,
        url: normalized,
        priority: widget.existing.where((e) => e.kind == _kind).length,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add private endpoint'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButton<NetworkKind>(
          value: _kind,
          isExpanded: true,
          items: [
            for (final k in NetworkKind.values)
              DropdownMenuItem(value: k, child: Text(k.label)),
          ],
          onChanged: (k) => setState(() => _kind = k ?? _kind),
        ),
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'URL',
            hintText: 'http://100.64.0.5:8080',
            errorText: _error,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Add')),
    ],
  );
}
