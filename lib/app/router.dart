import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/alerts/alerts_screen.dart';
import '../features/catalog/catalog_screen.dart';
import '../features/command/command_center_screen.dart';
import '../features/connectivity/connectivity_screen.dart';
import '../features/connectivity/profiles_screen.dart';
import '../features/dashboard/dashboard_edit_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/diagnostics/diagnostics_screen.dart';
import '../features/discovery/discover_screen.dart';
import '../features/host/containers_screen.dart';
import '../features/host/host_screen.dart';
import '../features/instance/instance_screen.dart';
import '../features/settings/pairing.dart';
import '../features/timeline/timeline_screen.dart';
import '../features/settings/settings_screen.dart';

GoRouter createRouter() => GoRouter(
  initialLocation: '/dashboard',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => _Shell(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/dashboard',
              builder: (_, _) => const DashboardScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/catalog',
              builder: (_, state) => CatalogScreen(
                key: ValueKey(state.uri.queryParameters['q']),
                initialQuery: state.uri.queryParameters['q'] ?? '',
              ),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/settings',
              builder: (_, _) => const SettingsScreen(),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/dashboard/edit',
      builder: (_, _) => const DashboardEditScreen(),
    ),
    GoRoute(path: '/command', builder: (_, _) => const CommandCenterScreen()),
    GoRoute(path: '/discover', builder: (_, _) => const DiscoverScreen()),
    GoRoute(path: '/alerts', builder: (_, _) => const AlertsScreen()),
    GoRoute(path: '/profiles', builder: (_, _) => const ProfilesScreen()),
    GoRoute(path: '/timeline', builder: (_, _) => const TimelineScreen()),
    GoRoute(
      path: '/diagnostics',
      builder: (_, state) =>
          DiagnosticsScreen(instanceId: state.uri.queryParameters['service']),
    ),
    GoRoute(
      path: '/connectivity',
      builder: (_, _) => const ConnectivityScreen(),
    ),
    GoRoute(path: '/pair/scan', builder: (_, _) => const PairScanScreen()),
    GoRoute(
      path: '/host/:id',
      builder: (_, state) => HostScreen(id: state.pathParameters['id']!),
    ),
    GoRoute(
      path: '/host/:id/containers',
      builder: (_, state) => ContainersScreen(
        hostId: state.pathParameters['id']!,
        initialFilter: state.uri.queryParameters['filter'],
      ),
    ),
    GoRoute(
      path: '/instance/:id',
      builder: (_, state) => InstanceScreen(id: state.pathParameters['id']!),
    ),
  ],
);

class _Shell extends StatelessWidget {
  const _Shell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) =>
            shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.apps_outlined),
            label: 'Catalog',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
