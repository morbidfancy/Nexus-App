import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/app.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/state/providers.dart';

void main() {
  testWidgets(
    'filters by support level and confirms adding a second instance',
    (tester) async {
      final store = InMemoryStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
          ],
          child: const NexusPulseApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Catalog'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilterChip, 'Link only'));
      await tester.pumpAndSettle();
      expect(find.text('WireGuard'), findsOneWidget);
      expect(find.text('Radarr'), findsNothing);
      await tester.tap(find.widgetWithText(FilterChip, 'Link only'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'radarr');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add Radarr'));
      await tester.pumpAndSettle();
      // Now on the instance screen; go back and add again.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add Radarr'));
      await tester.pumpAndSettle();
      expect(find.text('Radarr is already added'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(NexusPulseApp)),
      );
      expect(container.read(configProvider).requireValue.instances.length, 1);
    },
  );
}
