import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/security/app_lock_gate.dart';
import 'router.dart';
import 'theme.dart';

class NexusPulseApp extends StatefulWidget {
  const NexusPulseApp({super.key});

  @override
  State<NexusPulseApp> createState() => _NexusPulseAppState();
}

class _NexusPulseAppState extends State<NexusPulseApp> {
  final GoRouter _router = createRouter();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Nexus Pulse',
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: ThemeMode.dark,
      routerConfig: _router,
      builder: (context, child) =>
          AppLockGate(child: child ?? const SizedBox.shrink()),
    );
  }
}
