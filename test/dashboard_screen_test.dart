import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/app.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_settings.dart';
import 'package:nexus_pulse/state/providers.dart';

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
      find.textContaining('Unavailable · arrives in M4'),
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
}
