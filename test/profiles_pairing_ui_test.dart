import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/app.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/data/secret_store.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/state/providers.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import 'support/fixtures.dart';

const hostId = '0123456789abcdef0123456789abcdef';
final now = DateTime.utc(2026, 12, 1, 10);

void main() {
  late InMemorySecretStore secrets;

  Future<ProviderContainer> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    secrets = InMemorySecretStore();
    final raw = MockClient((r) async {
      switch (r.url.path) {
        case '/v1/health':
          return http.Response(
            jsonEncode({'status': 'ok', 'hostId': hostId}),
            200,
          );
        case '/v1/pair':
          return http.Response(
            jsonEncode({
              'deviceId': 'd1',
              'token': 't' * 43,
              'scopes': ['metrics', 'containers'],
              'hostId': hostId,
            }),
            200,
          );
        case '/v1/snapshot':
          return http.Response(
            jsonEncode({...sampleSnapshot().toJson(), 'hostId': hostId}),
            200,
          );
      }
      return http.Response('', 404);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configRepositoryProvider.overrideWithValue(
            ConfigRepository(InMemoryStore()),
          ),
          secretStoreProvider.overrideWithValue(secrets),
          clockProvider.overrideWithValue(() => now),
          rawHttpClientProvider.overrideWithValue(raw),
        ],
        child: const NexusPulseApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(NexusPulseApp)),
    );
  }

  testWidgets('profile switcher on the dashboard', (tester) async {
    final c = await pump(tester);
    expect(find.widgetWithText(Chip, 'Home'), findsOneWidget);
    await tester.tap(find.byTooltip('Switch profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remote').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Chip, 'Remote'), findsOneWidget);
    expect(c.read(configProvider).requireValue.profiles.activeId, 'remote');
  });

  testWidgets('pair by pasting a link, then confirm', (tester) async {
    final c = await pump(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste link'));
    await tester.pumpAndSettle();
    final link = PairingLink(
      agentUrl: Uri.parse('http://100.64.0.5:9465'),
      code: 'abcdefghijklmnopqrstuv',
      hostId: hostId,
      hostName: 'nexus',
      expiresAt: now.add(const Duration(minutes: 10)),
    );
    await tester.enterText(find.byType(TextField).last, link.toString());
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Confirmation shows the fingerprint and guesses Tailscale from 100.64/10.
    expect(find.text('Pair with nexus?'), findsOneWidget);
    expect(find.text('Host fingerprint: 0123-4567-89ab'), findsOneWidget);
    expect(find.text('Tailscale'), findsOneWidget);
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();

    final host = c.read(configProvider).requireValue.hosts.single;
    expect(host.hostId, hostId);
    expect(host.isPaired, isTrue);
    expect(host.scopes, {Scope.metrics, Scope.containers});
    expect(secrets.data['${host.id}.${MonitoredHost.tokenSecret}'], 't' * 43);
    expect(find.textContaining('paired · 0123-4567-89ab'), findsOneWidget);
  });

  testWidgets('an expired link is refused before any confirmation', (
    tester,
  ) async {
    final c = await pump(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste link'));
    await tester.pumpAndSettle();
    final expired = PairingLink(
      agentUrl: Uri.parse('http://100.64.0.5:9465'),
      code: 'abcdefghijklmnopqrstuv',
      hostId: hostId,
      hostName: 'nexus',
      expiresAt: now.subtract(const Duration(minutes: 1)),
    );
    await tester.enterText(find.byType(TextField).last, expired.toString());
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('expired'), findsOneWidget);
    expect(find.text('Pair with nexus?'), findsNothing);
    expect(c.read(configProvider).requireValue.hosts, isEmpty);
  });
}
