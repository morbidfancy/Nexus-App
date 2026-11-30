import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/app.dart';
import 'package:nexus_pulse/data/config_codec.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/data/profile_import.dart';
import 'package:nexus_pulse/state/providers.dart';

Widget app(InMemoryStore store) => ProviderScope(
  overrides: [
    configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
  ],
  child: const NexusPulseApp(),
);

void main() {
  testWidgets('boots on the dashboard and explains missing setup', (
    tester,
  ) async {
    await tester.pumpWidget(app(InMemoryStore()));
    await tester.pumpAndSettle();
    expect(find.textContaining('No base domain set'), findsOneWidget);
    expect(find.textContaining('No services yet'), findsOneWidget);
  });

  testWidgets('import a profile, add QUI, see a generated URL', (tester) async {
    final store = InMemoryStore();
    await tester.pumpWidget(app(store));
    await tester.pumpAndSettle();

    // Import a profile in Settings.
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import profile'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      jsonEncode({
        'format': profileFormat,
        'version': 1,
        'url': {
          'baseDomain': 'example.com',
          'subdomainOverrides': {'immich': 'photos'},
        },
      }),
    );
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    final domainField = tester.widget<TextField>(find.byType(TextField).first);
    expect(domainField.controller!.text, 'example.com');
    expect(find.text('photos'), findsOneWidget);

    // Add QUI from the catalog.
    await tester.tap(find.text('Catalog'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'qui');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add QUI'));
    await tester.pumpAndSettle();

    // The instance screen shows the generated route, labeled as generated.
    expect(find.text('https://qui.example.com/'), findsOneWidget);
    expect(find.text('Generated'), findsOneWidget);
    expect(find.text('Verified'), findsNothing);

    // Persisted with the current schema.
    final saved = jsonDecode(store.data[ConfigRepository.configKey]!) as Map;
    expect(saved['schemaVersion'], currentSchemaVersion);
    expect((saved['instances'] as List).single, containsPair('slug', 'qui'));
  });
}
