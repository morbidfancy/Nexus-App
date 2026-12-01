import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import '../../core/monitoring/pairing_client.dart';
import '../../domain/service_instance.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';

/// Guesses the network kind from the agent address.
NetworkKind guessKind(Uri url) {
  final parts = url.host.split('.').map(int.tryParse).toList();
  if (parts.length == 4 && parts.every((p) => p != null)) {
    final [a, b, ...] = parts.cast<int>();
    if (a == 100 && b >= 64 && b <= 127) return NetworkKind.tailscale;
    if (a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31)) {
      return NetworkKind.lan;
    }
  }
  if (url.host.endsWith('.ts.net')) return NetworkKind.tailscale;
  if (url.host.endsWith('.local') || url.host.endsWith('.lan')) {
    return NetworkKind.lan;
  }
  return NetworkKind.customHttps;
}

/// Pairs from a scanned or pasted link: parse, confirm with the user, check
/// the agent's identity, redeem, save. Shows the outcome.
Future<void> pairFromLink(
  BuildContext context,
  WidgetRef ref,
  String raw,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final PairingLink link;
  try {
    link = PairingLink.parse(raw);
  } on FormatException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return;
  }
  final now = ref.read(clockProvider)().toUtc();
  if (link.isExpired(now)) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'This pairing code has expired. Create a new one on the host.',
        ),
      ),
    );
    return;
  }
  final confirmed = await showDialog<(String, NetworkKind)>(
    context: context,
    builder: (_) => _ConfirmPairingDialog(link: link, now: now),
  );
  if (confirmed == null || !context.mounted) return;
  final (name, kind) = confirmed;
  final outcome = await redeemPairing(
    ref.read(rawHttpClientProvider),
    link,
    now: ref.read(clockProvider)().toUtc(),
  );
  switch (outcome) {
    case Paired(:final result):
      final host = await ref
          .read(configProvider.notifier)
          .addPairedHost(link: link, result: result, kind: kind, name: name);
      unawaited(ref.read(hostMetricsProvider.notifier).refresh(host));
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Paired with ${host.name}. Allowed: '
            '${result.scopes.map((s) => s.name).join(', ')}.',
          ),
        ),
      );
    case PairingFailed(:final message):
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Not paired'),
          content: Text(message),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
  }
}

class _ConfirmPairingDialog extends StatefulWidget {
  const _ConfirmPairingDialog({required this.link, required this.now});
  final PairingLink link;
  final DateTime now;

  @override
  State<_ConfirmPairingDialog> createState() => _ConfirmPairingDialogState();
}

class _ConfirmPairingDialogState extends State<_ConfirmPairingDialog> {
  late final _name = TextEditingController(text: widget.link.hostName);
  late var _kind = guessKind(widget.link.agentUrl);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final minutes = link.expiresAt.difference(widget.now).inMinutes;
    return AlertDialog(
      title: Text('Pair with ${link.hostName}?'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Host fingerprint: ${shortFingerprint(link.hostId)}'),
            const Text(
              'Check it matches the fingerprint printed on the host.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            Text('Agent address: ${link.agentUrl}'),
            Text(
              'Code expires in ${minutes < 1 ? 'less than a minute' : '$minutes min'}',
            ),
            if (_kind == NetworkKind.customHttps)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'This address does not look private. Monitoring should be '
                  'reached over Tailscale or another private network.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Name in Nexus Pulse',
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
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (_name.text, _kind)),
          child: const Text('Pair'),
        ),
      ],
    );
  }
}

/// Pair actions for the Monitoring settings section.
class PairButtons extends ConsumerWidget {
  const PairButtons({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Wrap(
      spacing: 8,
      children: [
        FilledButton.icon(
          onPressed: () async {
            final raw = await context.push<String>('/pair/scan');
            if (raw != null && context.mounted) {
              await pairFromLink(context, ref, raw);
            }
          },
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Pair with QR code'),
        ),
        OutlinedButton.icon(
          onPressed: () async {
            final raw = await showTextInputDialog(
              context,
              title: 'Paste pairing link',
              hint: 'nexuspulse://pair?…',
              actionLabel: 'Continue',
              maxLines: 3,
            );
            if (raw != null && context.mounted) {
              await pairFromLink(context, ref, raw);
            }
          },
          icon: const Icon(Icons.link),
          label: const Text('Paste link'),
        ),
      ],
    );
  }
}

/// Camera scanner that returns the first Nexus Pulse pairing link it sees.
class PairScanScreen extends StatefulWidget {
  const PairScanScreen({super.key});

  @override
  State<PairScanScreen> createState() => _PairScanScreenState();
}

class _PairScanScreenState extends State<PairScanScreen> {
  var _done = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan pairing code')),
      body: Stack(
        children: [
          MobileScanner(
            onDetect: (capture) {
              if (_done) return;
              for (final b in capture.barcodes) {
                final value = b.rawValue;
                if (value != null && value.startsWith('$pairingScheme://')) {
                  _done = true;
                  context.pop(value);
                  return;
                }
              }
            },
          ),
          const Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Run "nexus-pulse-agent pair --name <phone>" on the host and '
                'point the camera at the code.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
