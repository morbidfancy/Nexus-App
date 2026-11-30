import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/health/health_result.dart';
import '../domain/integration.dart';
import '../domain/url_resolver.dart';

class UrlStateChip extends StatelessWidget {
  const UrlStateChip(this.state, {super.key});
  final UrlState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (state) {
      UrlState.verified => (Colors.green.shade800, Colors.white),
      UrlState.reachable => (Colors.teal.shade700, Colors.white),
      UrlState.unavailable => (scheme.errorContainer, scheme.onErrorContainer),
      UrlState.configured => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      UrlState.generated => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        state.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
        semanticsLabel: 'URL state: ${state.label}',
      ),
    );
  }
}

class IntegrationTypeChip extends StatelessWidget {
  const IntegrationTypeChip(this.type, {super.key});
  final IntegrationType type;

  @override
  Widget build(BuildContext context) => Text(
    type.label,
    style: Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
  );
}

/// Human-readable summary of a check result.
String describeHealth(HealthResult r) => switch (r) {
  Verified(:final latency, :final version) =>
    'Verified in ${latency.inMilliseconds} ms'
        '${version != null ? ' · v$version' : ''}',
  Reachable(:final latency, :final detail) =>
    '$detail (${latency.inMilliseconds} ms)',
  NeedsSignIn(:final provider) => 'Reachable · sign-in required ($provider)',
  Unavailable(:final reason) => reason,
  Unconfigured(:final reason) => reason,
};

/// Opens [uri] in the external browser, the default launch behavior.
Future<void> openExternally(BuildContext context, Uri uri) async {
  final messenger = ScaffoldMessenger.of(context);
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok) {
    messenger.showSnackBar(
      const SnackBar(content: Text('No browser could open this URL')),
    );
  }
}

IconData integrationIcon(String name) => switch (name) {
  'movie' => Icons.movie_outlined,
  'tv' => Icons.tv_outlined,
  'music' => Icons.library_music_outlined,
  'search' => Icons.manage_search,
  'bolt' => Icons.bolt_outlined,
  'request' => Icons.playlist_add,
  'download' => Icons.download_outlined,
  'router' => Icons.alt_route,
  'dns' => Icons.dns_outlined,
  'key' => Icons.key_outlined,
  'lock' => Icons.lock_outline,
  'vpn' => Icons.vpn_lock_outlined,
  'monitor' => Icons.monitor_heart_outlined,
  'inventory' => Icons.inventory_2_outlined,
  'photo' => Icons.photo_library_outlined,
  'folder' => Icons.folder_outlined,
  'sync' => Icons.sync,
  'code' => Icons.code,
  'dashboard' => Icons.dashboard_outlined,
  _ => Icons.apps_outlined,
};

/// Asks for one text value. The dialog owns its controller, so nothing is
/// disposed while the closing animation still uses it.
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  required String actionLabel,
  String? label,
  String? hint,
  int maxLines = 1,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextInputDialog(
    title: title,
    actionLabel: actionLabel,
    label: label,
    hint: hint,
    maxLines: maxLines,
  ),
);

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.actionLabel,
    required this.maxLines,
    this.label,
    this.hint,
  });

  final String title;
  final String actionLabel;
  final String? label;
  final String? hint;
  final int maxLines;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLines: widget.maxLines,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: Text(widget.actionLabel),
      ),
    ],
  );
}
