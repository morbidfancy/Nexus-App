import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/app.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';
import 'package:nexus_pulse/data/secret_store.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/state/providers.dart';

import 'support/fixtures.dart';

Future<ProviderContainer> pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 5000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = InMemoryStore();
  await ConfigRepository(store).save(
    AppConfig(
      url: const UrlSettings(baseDomain: 'example.com'),
      instances: const [
        ServiceInstance(
          id: 'jellyfin',
          integrationSlug: 'jellyfin',
          displayName: 'Jellyfin',
          slug: 'jellyfin',
          favorite: true,
        ),
      ],
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
      ],
      child: const NexusPulseApp(),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(NexusPulseApp)));
}

void main() {
  testWidgets('monitoring widgets say unavailable instead of showing numbers', (
    tester,
  ) async {
    await pumpApp(tester);
    for (final label in [
      'CPU',
      'RAM and swap',
      'Storage',
      'Network throughput',
      'Container health',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(
      find.textContaining('No monitoring agent configured'),
      findsNWidgets(5),
    );
    expect(find.textContaining('Unavailable · arrives in M5'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.text('Not checked yet'), findsOneWidget);
    expect(find.text('Jellyfin'), findsWidgets);
  });

  testWidgets('hiding a widget in the editor removes it and persists', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    await tester.tap(find.byTooltip('Edit dashboard'));
    await tester.pumpAndSettle();
    final cpuTile = find.widgetWithText(ListTile, 'CPU');
    await tester.tap(
      find.descendant(of: cpuTile, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('CPU'), findsNothing);
    final cpu = container
        .read(configProvider)
        .requireValue
        .dashboard
        .active
        .widgets
        .firstWhere((w) => w.kind.name == 'cpu');
    expect(cpu.visible, isFalse);
  });

  testWidgets('Command Center: typing and pressing Enter shows the service', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Command Center'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'find jellyfin');
    await tester.pumpAndSettle();
    expect(find.text('Open Jellyfin'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    // The instance screen shows the generated address.
    expect(find.text('https://jellyfin.example.com/'), findsOneWidget);
  });

  testWidgets('with an agent, host widgets show measured values', (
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
              MockClient(
                (_) async =>
                    http.Response(jsonEncode(sampleSnapshot().toJson()), 200),
              ),
            ),
          ),
        ],
        child: const NexusPulseApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('13%'), findsOneWidget); // CPU
    expect(find.text('25%'), findsOneWidget); // RAM
    expect(find.text('8 cores'), findsOneWidget);
    expect(find.text('/ · 25%'), findsOneWidget);
    expect(find.text('↓ 2.0 KB/s'), findsOneWidget);
    expect(find.textContaining('Nexus · online'), findsOneWidget);
    expect(find.text('No swap configured'), findsOneWidget);

    await tester.tap(find.text('8 cores'));
    await tester.pumpAndSettle();
    expect(find.text('Debian GNU/Linux 12'), findsOneWidget);
    expect(find.textContaining('Unsupported · Not collected'), findsWidgets);
  });
}
