import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'data/config_repository.dart';
import 'state/providers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final repository = ConfigRepository(
    SharedPreferencesStore(SharedPreferencesAsync()),
  );
  runApp(
    ProviderScope(
      overrides: [configRepositoryProvider.overrideWithValue(repository)],
      child: const NexusPulseApp(),
    ),
  );
}
