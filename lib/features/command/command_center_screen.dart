import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/command_center.dart';
import '../../domain/host_status.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';

/// Global search and navigation. Results only navigate or open a service in
/// the browser; nothing here changes infrastructure.
class CommandCenterScreen extends ConsumerStatefulWidget {
  const CommandCenterScreen({super.key});

  @override
  ConsumerState<CommandCenterScreen> createState() =>
      _CommandCenterScreenState();
}

class _CommandCenterScreenState extends ConsumerState<CommandCenterScreen> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<CommandResult> _results() {
    final config = ref.watch(configProvider).value;
    if (config == null) return const [];
    final metrics = ref.watch(hostMetricsProvider);
    final now = ref.watch(clockProvider)();
    return searchCommands(
      _query,
      CommandContext(
        hosts: [
          for (final h in config.hosts)
            HostView(
              id: h.id,
              name: h.name,
              snapshot: metrics[h.id]?.snapshot,
              freshness: hostFreshness(
                metrics[h.id] ?? const HostState(),
                now: now,
                refreshInterval: config.dashboard.active.refreshInterval,
              ),
            ),
        ],
        instances: config.instances,
        integrations: ref.watch(registryProvider).all,
        settings: config.url,
        checks: ref.watch(healthChecksProvider),
        now: ref.watch(clockProvider)(),
        resolver: ref.watch(resolverProvider),
        profile: config.profiles.active,
      ),
    );
  }

  Future<void> _run(CommandResult r) async {
    switch (r) {
      case OpenServiceResult(:final instance, :final uri):
        unawaited(ref.read(configProvider.notifier).markOpened(instance.id));
        await openExternally(context, uri);
      case ShowServiceResult(:final instance):
        context.pop();
        unawaited(context.push('/instance/${instance.id}'));
      case AddServiceResult(:final integration):
        context.pop();
        context.go(
          Uri(
            path: '/catalog',
            queryParameters: {'q': integration.name},
          ).toString(),
        );
      case NavigateResult(:final route):
        context.pop();
        if (route == '/dashboard/edit' ||
            route == '/timeline' ||
            route == '/diagnostics' ||
            route.startsWith('/host/')) {
          unawaited(context.push(route));
        } else {
          context.go(route);
        }
      case InfoResult():
        break;
    }
  }

  IconData _icon(CommandResult r) => switch (r) {
    OpenServiceResult() => Icons.open_in_new,
    ShowServiceResult() => Icons.chevron_right,
    AddServiceResult() => Icons.add_circle_outline,
    NavigateResult() => Icons.arrow_forward,
    InfoResult() => Icons.info_outline,
  };

  @override
  Widget build(BuildContext context) {
    final results = _results();
    final actionable = results.where((r) => r is! InfoResult).toList();
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.go,
          decoration: const InputDecoration(
            hintText: 'Open Jellyfin, unhealthy, storage, settings…',
            border: InputBorder.none,
          ),
          onChanged: (v) => setState(() => _query = v),
          // Enter runs the top actionable result.
          onSubmitted: (_) {
            if (actionable.isNotEmpty) unawaited(_run(actionable.first));
          },
        ),
      ),
      body: ListView.separated(
        itemCount: results.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final r = results[index];
          final isInfo = r is InfoResult;
          return ListTile(
            minTileHeight: 56,
            leading: Icon(_icon(r)),
            title: Text(r.title),
            subtitle: Text(r.subtitle),
            enabled: true,
            onTap: isInfo ? null : () => unawaited(_run(r)),
          );
        },
      ),
    );
  }
}
