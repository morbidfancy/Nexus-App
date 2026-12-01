import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/app.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/data/secret_store.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/state/providers.dart';

import 'support/fixtures.dart';

Map<String, Object?> container(String name, String state, String status) => {
  'name': name,
  'image': 'img',
  'state': state,
  'status': status,
  'health': {'state': 'unsupported', 'reason': 'none'},
  'cpuPercent': {'state': 'unsupported', 'reason': 'x'},
  'memoryBytes': {'state': 'unsupported', 'reason': 'x'},
  'memoryLimitBytes': {'state': 'unsupported', 'reason': 'x'},
  'restartCount': {'state': 'unsupported', 'reason': 'x'},
};

void main() {
  testWidgets('container widget opens a read-only list with filters', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = InMemoryStore();
    final secrets = InMemorySecretStore();
    await secrets.write('nexus', MonitoredHost.tokenSecret, 'k' * 40);
    await ConfigRepository(store).save(
      AppConfig(
        hosts: const [
          MonitoredHost(
            id: 'nexus',
            name: 'Nexus',
            kind: NetworkKind.tailscale,
            url: 'http://100.64.0.5:9465',
          ),
        ],
      ),
    );
    final snapshot = {
      ...sampleSnapshot().toJson(),
      'containers': {
        'state': 'ok',
        'value': [
          container('jellyfin', 'running', 'Up 2 hours (healthy)')
            ..['health'] = {'state': 'ok', 'value': 'healthy'},
          container('radarr', 'running', 'Up 1 hour (unhealthy)')
            ..['health'] = {'state': 'ok', 'value': 'unhealthy'},
          container('backup-job', 'exited', 'Exited (0) 3 hours ago'),
        ],
      },
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
          secretStoreProvider.overrideWithValue(secrets),
          clockProvider.overrideWithValue(
            () => DateTime.utc(2026, 12, 1, 10, 0, 5),
          ),
          httpClientProvider.overrideWithValue(
            ReadOnlyClient(
              MockClient((_) async => http.Response(jsonEncode(snapshot), 200)),
            ),
          ),
        ],
        child: const NexusPulseApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 / 3 running'), findsOneWidget);
    expect(find.text('1 unhealthy or restarting'), findsOneWidget);

    await tester.tap(find.text('2 / 3 running'));
    await tester.pumpAndSettle();
    expect(
      find.text('3 containers · 2 running · 1 stopped · 1 unhealthy'),
      findsOneWidget,
    );
    // Problems first.
    final names = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((t) => (t.title! as Text).data)
        .toList();
    expect(names.first, 'radarr');

    await tester.tap(find.widgetWithText(ChoiceChip, 'Stopped'));
    await tester.pumpAndSettle();
    expect(find.text('backup-job'), findsOneWidget);
    expect(find.text('jellyfin'), findsNothing);
    // Read-only: no management actions anywhere on the screen.
    for (final word in ['Restart', 'Stop', 'Start', 'Remove']) {
      expect(find.widgetWithText(TextButton, word), findsNothing);
      expect(find.widgetWithText(FilledButton, word), findsNothing);
    }
  });
}
