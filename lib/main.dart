import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'data/config_repository.dart';
import 'data/metrics_cache.dart';
import 'state/providers.dart';
import 'state/timeline.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final store = SharedPreferencesStore(SharedPreferencesAsync());
  final repository = ConfigRepository(store);
  runApp(
    ProviderScope(
      overrides: [
        configRepositoryProvider.overrideWithValue(repository),
        metricsCacheProvider.overrideWithValue(MetricsCache(store)),
        timelineStoreProvider.overrideWithValue(store),
      ],
      child: const NexusPulseApp(),
    ),
  );
}
