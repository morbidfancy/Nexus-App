import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/theme.dart';
import 'package:nexus_pulse/core/monitoring/agent_client.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/data/secret_store.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/features/alerts/alerts_screen.dart';
import 'package:nexus_pulse/state/providers.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

final now = DateTime.utc(2026, 12, 1, 10);

AlertsReport report({bool editable = true, int disk = 90}) => AlertsReport(
  rules: AlertRules(diskPercent: disk),
  active: [
    ActiveAlert(
      key: 'disk:/srv',
      title: 'Disk /srv 93% full',
      since: now.subtract(const Duration(minutes: 12)),
    ),
  ],
  history: [
    AlertEvent(
      at: now.subtract(const Duration(minutes: 12)),
      kind: AlertEventKind.fired,
      title: 'Disk /srv 93% full',
      key: 'disk:/srv',
      delivered: true,
    ),
  ],
  deliveryConfigured: true,
  rulesEditable: editable,
);

MonitoredHost host({Set<Scope>? scopes, String? deviceId = 'dev1'}) =>
    MonitoredHost(
      id: 'nexus',
      name: 'Nexus',
      kind: NetworkKind.lan,
      url: 'http://192.168.1.5:9465',
      deviceId: deviceId,
      scopes: scopes ?? const {Scope.metrics, Scope.containers},
    );

void main() {
  late List<http.Request> requests;
  late http.Response Function(http.Request) answer;

  Future<ProviderContainer> make(MonitoredHost h) async {
    final store = InMemoryStore();
    await ConfigRepository(store).save(AppConfig(hosts: [h]));
    final secrets = InMemorySecretStore();
    await secrets.write('nexus', MonitoredHost.tokenSecret, 't' * 40);
    final c = ProviderContainer(
      overrides: [
        configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
        secretStoreProvider.overrideWithValue(secrets),
        clockProvider.overrideWithValue(() => now),
        rawHttpClientProvider.overrideWithValue(
          MockClient((r) async {
            requests.add(r);
            return answer(r);
          }),
        ),
      ],
    );
    addTearDown(c.dispose);
    await c.read(configProvider.future);
    return c;
  }

  setUp(() {
    requests = [];
    answer = (r) => switch ((r.method, r.url.path)) {
      ('GET', '/v1/alerts') => http.Response(
        jsonEncode(report().toJson()),
        200,
      ),
      ('PUT', '/v1/alerts/rules') => http.Response(
        jsonEncode(report(disk: 95).toJson()),
        200,
      ),
      ('POST', '/v1/alerts/test') => http.Response(
        '{"error":"ntfy answered HTTP 403"}',
        502,
      ),
      _ => http.Response('{}', 404),
    };
  });

  test('reads alerts and saves rules with the token', () async {
    final c = await make(host(scopes: {Scope.metrics, Scope.alerts}));
    await c.read(alertsProvider.notifier).refreshAll();
    expect(
      c.read(alertsProvider)['nexus']!.report!.active.single.key,
      'disk:/srv',
    );
    expect(requests.single.headers['Authorization'], 'Bearer ${'t' * 40}');

    final error = await c
        .read(alertsProvider.notifier)
        .saveRules('nexus', const AlertRules(diskPercent: 95));
    expect(error, isNull);
    final put = requests.last;
    expect(put.method, 'PUT');
    expect((jsonDecode(put.body) as Map)['diskPercent'], 95);
    expect(c.read(alertsProvider)['nexus']!.report!.rules.diskPercent, 95);

    expect(
      await c.read(alertsProvider.notifier).sendTest('nexus'),
      'ntfy answered HTTP 403',
    );
  });

  test('older agents and failures keep the last report', () async {
    final c = await make(host());
    await c.read(alertsProvider.notifier).refreshAll();
    answer = (_) => http.Response('{}', 404);
    await c.read(alertsProvider.notifier).refreshAll();
    final state = c.read(alertsProvider)['nexus']!;
    expect(state.report, isNotNull);
    expect(state.error!.message, contains('Update it to 0.3.0'));
  });

  test('the alert writes are the only ones allowed, and only there', () async {
    final raw = MockClient((r) async => http.Response('{}', 200));
    // A rules PUT through the read-only client used for reads is refused.
    expect(
      () =>
          ReadOnlyClient(raw)
              .send(http.Request('PUT', Uri.parse('http://a/v1/alerts/rules'))),
      throwsA(isA<ReadOnlyViolation>()),
    );
    final r = await putAlertRules(
      raw,
      Uri.parse('http://a'),
      't' * 40,
      const AlertRules(),
    );
    expect(r, isA<AlertsReport>());
  });

  test('who may manage rules', () {
    expect(canManageAlerts(host()), isFalse);
    expect(
      canManageAlerts(host(scopes: {Scope.metrics, Scope.alerts})),
      isTrue,
    );
    // The operator's static token has every permission.
    expect(canManageAlerts(host(deviceId: null)), isTrue);
  });

  Future<void> pumpScreen(WidgetTester tester, MonitoredHost h) async {
    final store = InMemoryStore();
    await ConfigRepository(store).save(AppConfig(hosts: [h]));
    final secrets = InMemorySecretStore();
    await secrets.write('nexus', MonitoredHost.tokenSecret, 't' * 40);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
          secretStoreProvider.overrideWithValue(secrets),
          clockProvider.overrideWithValue(() => now),
          rawHttpClientProvider.overrideWithValue(
            MockClient((r) async {
              requests.add(r);
              return answer(r);
            }),
          ),
        ],
        child: MaterialApp(theme: darkTheme, home: const AlertsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('screen shows active alerts; rules read-only without scope', (
    tester,
  ) async {
    await pumpScreen(tester, host());
    expect(find.text('Disk /srv 93% full'), findsOneWidget);
    expect(find.text('Since 12 min ago'), findsOneWidget);
    expect(find.textContaining('Read only: pair this phone'), findsOneWidget);
    expect(find.text('Save rules'), findsNothing);
  });

  testWidgets('with the alerts scope, edits are saved on the agent', (
    tester,
  ) async {
    await pumpScreen(tester, host(scopes: {Scope.metrics, Scope.alerts}));
    expect(find.text('Send test'), findsOneWidget);
    final save = find.widgetWithText(FilledButton, 'Save rules');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.ensureVisible(find.text('Container unhealthy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Container unhealthy'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final put = requests.lastWhere((r) => r.method == 'PUT');
    expect((jsonDecode(put.body) as Map)['containerUnhealthy'], isFalse);
    expect(find.text('Rules saved on Nexus'), findsOneWidget);
  });
}
