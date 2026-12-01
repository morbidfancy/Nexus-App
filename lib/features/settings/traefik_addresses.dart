import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/service_instance.dart';
import '../../domain/url_settings.dart';
import '../../state/providers.dart';

const _kinds = [NetworkKind.tailscale, NetworkKind.lan, NetworkKind.wireguard];

/// Traefik's address on private networks, for "Traefik over Tailscale".
class TraefikAddressesSection extends ConsumerStatefulWidget {
  const TraefikAddressesSection(this.settings, {super.key});
  final UrlSettings settings;

  @override
  ConsumerState<TraefikAddressesSection> createState() =>
      _TraefikAddressesSectionState();
}

class _TraefikAddressesSectionState
    extends ConsumerState<TraefikAddressesSection> {
  late final _controllers = {
    for (final k in _kinds)
      k: TextEditingController(text: widget.settings.traefikAddresses[k.name]),
  };
  final _errors = <NetworkKind, String>{};

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    _errors.clear();
    final values = <String, String>{};
    for (final k in _kinds) {
      final v = _controllers[k]!.text.trim();
      if (v.isEmpty) continue;
      if (!isValidHostPort(v)) {
        _errors[k] =
            'Use an address such as 100.64.0.5 or nexus.tailnet.ts.net:443';
      } else {
        values[k.name] = v;
      }
    }
    setState(() {});
    if (_errors.isNotEmpty) return;
    await ref
        .read(configProvider.notifier)
        .setUrlSettings(widget.settings.copyWith(traefikAddresses: values));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Traefik addresses saved')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Reach Traefik over private networks', style: t.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'When your service domains do not resolve to a reachable address, '
          'for example under a VPN app such as unbraid with Proton VPN, '
          'Nexus Pulse can connect to Traefik’s address on Tailscale or your '
          'LAN while keeping the domain for TLS and routing. Profiles use it '
          'as "Traefik over Tailscale".',
        ),
        for (final k in _kinds)
          TextField(
            controller: _controllers[k],
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Traefik on ${k.label}',
              hintText: k == NetworkKind.tailscale
                  ? '100.64.0.5 or nexus.tailnet.ts.net'
                  : k == NetworkKind.lan
                  ? '192.168.1.10'
                  : '10.8.0.1',
              errorText: _errors[k],
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _save, child: const Text('Save addresses')),
        const SizedBox(height: 4),
        Text(
          'Traefik must listen on that address, and its certificate must cover '
          'your service domains. Diagnostics check both.',
          style: t.bodySmall,
        ),
      ],
    );
  }
}
