import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/profile.dart';
import '../../state/providers.dart';
import '../../ui/widgets.dart';
import 'auto_profile_section.dart';

/// Create, edit and switch Nexus profiles (Home, Remote, Hospital, Travel…).
class ProfilesScreen extends ConsumerWidget {
  const ProfilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider).value;
    if (config == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final prefs = config.profiles;
    final profile = prefs.active;
    final controller = ref.read(configProvider.notifier);
    Future<void> save(NexusProfile p) =>
        controller.setProfiles(prefs.replace(p));

    final enabled = profile.order;
    final disabled = allConnectivities
        .where((c) => !enabled.contains(c))
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Profiles')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const AutoProfileSection(),
          const Divider(height: 32),
          Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: profile.id,
                  items: [
                    for (final p in prefs.profiles)
                      DropdownMenuItem(value: p.id, child: Text(p.name)),
                  ],
                  onChanged: (id) {
                    if (id != null) controller.setActiveProfile(id);
                  },
                ),
              ),
              IconButton(
                tooltip: 'New profile (copy of this one)',
                icon: const Icon(Icons.library_add_outlined),
                onPressed: () async {
                  final name = await showTextInputDialog(
                    context,
                    title: 'New profile',
                    label: 'Name',
                    hint: 'Hospital',
                    actionLabel: 'Create',
                  );
                  if (name != null) {
                    await controller.setProfiles(prefs.duplicateActive(name));
                  }
                },
              ),
              IconButton(
                tooltip: 'Rename profile',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () async {
                  final name = await showTextInputDialog(
                    context,
                    title: 'Rename profile',
                    label: 'Name',
                    hint: profile.name,
                    actionLabel: 'Rename',
                  );
                  if (name != null && name.trim().isNotEmpty) {
                    await save(profile.copyWith(name: name.trim()));
                  }
                },
              ),
              IconButton(
                tooltip: 'Delete profile',
                icon: const Icon(Icons.delete_outline),
                onPressed: prefs.profiles.length <= 1
                    ? null
                    : () => controller.setProfiles(prefs.remove(profile.id)),
              ),
            ],
          ),
          const Text(
            'Switching profiles changes how services are reached and what the '
            'dashboard shows. It never changes credentials or pairings.',
          ),
          const SizedBox(height: 16),
          Text(
            'Connectivity order',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text(
            'Addresses are tried in this order. Anything not listed is never '
            'used, so the public route is only tried if it is listed here.',
          ),
          if (profile.allowsPublicRoute)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'This profile may use the Traefik route, which can be public.',
                style: TextStyle(color: Colors.amber.shade700),
              ),
            ),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) {
              final list = [...enabled];
              final item = list.removeAt(from);
              list.insert(to.clamp(0, list.length), item);
              save(profile.copyWith(order: list));
            },
            children: [
              for (final (i, c) in enabled.indexed)
                ListTile(
                  key: ValueKey(connectivityKey(c)),
                  contentPadding: EdgeInsets.zero,
                  leading: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_handle),
                  ),
                  title: Text('${i + 1}. ${connectivityLabel(c)}'),
                  trailing: Switch(
                    value: true,
                    onChanged: (_) => save(
                      profile.copyWith(
                        order: enabled.where((x) => x != c).toList(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          for (final c in disabled)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.block, size: 20),
              title: Text(connectivityLabel(c)),
              subtitle: const Text('Not used in this profile'),
              trailing: Switch(
                value: false,
                onChanged: (_) =>
                    save(profile.copyWith(order: [...enabled, c])),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            'Dashboard layout',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          DropdownButton<String?>(
            isExpanded: true,
            value: profile.dashboardLayoutId,
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('Keep the current layout'),
              ),
              for (final l in config.dashboard.layouts)
                DropdownMenuItem(value: l.id, child: Text(l.name)),
            ],
            onChanged: (id) => save(profile.copyWith(dashboardLayoutId: id)),
          ),
          const SizedBox(height: 16),
          Text('Notifications', style: Theme.of(context).textTheme.titleMedium),
          SegmentedButton<NotificationPreference>(
            segments: [
              for (final n in NotificationPreference.values)
                ButtonSegment(value: n, label: Text(n.label)),
            ],
            selected: {profile.notifications},
            onSelectionChanged: (s) =>
                save(profile.copyWith(notifications: s.single)),
          ),
          const Text(
            'Alerts arrive in M7; this preference is stored for them.',
          ),
          const SizedBox(height: 16),
          Text(
            'Visible services',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (config.instances.isEmpty) const Text('No services yet.'),
          for (final i in config.instances)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: !profile.hiddenInstanceIds.contains(i.id),
              title: Text(i.displayName),
              onChanged: (show) => save(
                profile.copyWith(
                  hiddenInstanceIds: show == true
                      ? ({...profile.hiddenInstanceIds}..remove(i.id))
                      : {...profile.hiddenInstanceIds, i.id},
                ),
              ),
            ),
        ],
      ),
    );
  }
}
