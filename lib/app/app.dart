import 'package:material_ui/material_ui.dart';

import 'router.dart';
import 'theme.dart';

class NexusPulseApp extends StatelessWidget {
  const NexusPulseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Nexus Pulse',
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: ThemeMode.dark,
      routerConfig: appRouter,
    );
  }
}
