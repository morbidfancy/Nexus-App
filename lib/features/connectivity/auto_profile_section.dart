import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../state/auto_profile.dart';
import '../../state/providers.dart';

/// Automatic switching between a home and an away profile.
class AutoProfileSection extends ConsumerWidget {
  const AutoProfileSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider).value;
    if (config == null) return const SizedBox.shrink();
    final prefs = config.autoProfile;
    final profiles = config.profiles.profiles;
    final status = ref.watch(autoProfileProvider);
    final hasLan = config.url.traefikAddresses.containsKey('lan');
    final controller = ref.read(configProvider.notifier);

    Widget picker(String label, String value, void Function(String) set) =>
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          trailing: DropdownButton<String>(
            value: profiles.any((p) => p.id == value) ? value : null,
            hint: const Text('Choose'),
            items: [
              for (final p in profiles)
                DropdownMenuItem(value: p.id, child: Text(p.name)),
            ],
            onChanged: (id) {
              if (id != null) set(id);
            },
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Switch automatically'),
          subtitle: Text(
            hasLan
                ? 'Home profile when Traefik answers on its LAN address, '
                      'away profile otherwise. Choosing a profile by hand '
                      'turns this off.'
                : 'Set Traefik\'s LAN address in Settings first.',
          ),
          value: prefs.enabled,
          onChanged: hasLan
              ? (on) async {
                  await controller.setAutoProfile(prefs.copyWith(enabled: on));
                  if (on) {
                    unawaited(
                      ref.read(autoProfileProvider.notifier).evaluate(),
                    );
                  }
                }
              : null,
        ),
        if (prefs.enabled) ...[
          picker(
            'At home',
            prefs.homeProfileId,
            (id) => unawaited(
              controller.setAutoProfile(prefs.copyWith(homeProfileId: id)),
            ),
          ),
          picker(
            'Away',
            prefs.awayProfileId,
            (id) => unawaited(
              controller.setAutoProfile(prefs.copyWith(awayProfileId: id)),
            ),
          ),
          if (status != null)
            Text(
              '${switch (status.atHome) {
                true => 'Last check: at home',
                false => 'Last check: away',
                null => 'Last check: nothing to test',
              }} · ${formatAgo(ref.read(clockProvider)().difference(status.at))}',
              style: TextStyle(color: Theme.of(context).hintColor),
            ),
        ],
      ],
    );
  }
}
