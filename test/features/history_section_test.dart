import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/app/theme.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/data/secret_store.dart';
import 'package:nexus_pulse/domain/monitored_host.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/features/host/history_section.dart';
import 'package:nexus_pulse/state/providers.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

HostHistory sample() {
  final t0 = DateTime.utc(2026, 12, 1, 9);
  return HostHistory(
    stepSeconds: 60,
    points: [
      for (var i = 0; i < 60; i++)
        HistoryPoint(
          at: t0.add(Duration(minutes: i)),
          cpuPercent: 20 + 15 * math.sin(i / 6),
          memoryPercent: 40 + i / 6,
          diskPercent: 71,
          // A gap the line must not bridge.
          rxBytesPerSecond: i >= 30 && i < 33
              ? null
              : 2e6 + 1.5e6 * math.sin(i / 4),
          txBytesPerSecond: 4e5 + 2e5 * math.cos(i / 5),
        ),
    ],
  );
}

void main() {
  late List<Uri> requests;
  late http.Response Function(http.Request) answer;

  Future<void> pump(WidgetTester tester) async {
    final store = InMemoryStore();
    await ConfigRepository(store).save(
      AppConfig(
        hosts: const [
          MonitoredHost(
            id: 'nexus',
            name: 'Nexus',
            kind: NetworkKind.lan,
            url: 'http://192.168.1.5:9465',
          ),
        ],
      ),
    );
    final secrets = InMemorySecretStore();
    await secrets.write('nexus', MonitoredHost.tokenSecret, 't' * 40);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
          secretStoreProvider.overrideWithValue(secrets),
          rawHttpClientProvider.overrideWithValue(
            MockClient((r) async {
              requests.add(r.url);
              return answer(r);
            }),
          ),
        ],
        child: MaterialApp(
          theme: darkTheme,
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: RepaintBoundary(
                child: ColoredBox(
                  color: Color(0xFF131318),
                  child: HistorySection('nexus'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    requests = [];
    answer = (_) => http.Response(jsonEncode(sample().toJson()), 200);
  });

  testWidgets('fetches the chosen window and draws four charts', (
    tester,
  ) async {
    await pump(tester);
    expect(requests.single.path, '/v1/history');
    expect(requests.single.queryParameters['window'], '1h');
    expect(find.textContaining('CPU ·'), findsOneWidget);
    expect(find.text('Network per second'), findsOneWidget);

    await tester.tap(find.text('24h'));
    await tester.pumpAndSettle();
    expect(requests.last.queryParameters['window'], '24h');
  });

  testWidgets('older agents get an update hint', (tester) async {
    answer = (_) => http.Response('{}', 404);
    await pump(tester);
    expect(find.textContaining('Update it to 0.3.0'), findsOneWidget);
  });

  // Renders the charts with real fonts for a visual check:
  // HISTORY_PNG=/path/out.png flutter test test/features/history_section_test.dart
  final out = Platform.environment['HISTORY_PNG'];
  testWidgets('render', skip: out == null, (tester) async {
    final font = FontLoader('Roboto')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File(
              '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
              'material_fonts/Roboto-Regular.ttf',
            ).readAsBytesSync(),
          ),
        ),
      );
    await font.load();
    tester.view.physicalSize = const Size(1080, 2000);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await pump(tester);
    // Touch the network chart to show the crosshair and tooltip.
    final net = find.text('Network per second');
    await tester.startGesture(tester.getCenter(net) + const Offset(40, 70));
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).last,
    );
    final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
    final bytes = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.png),
    );
    File(out!).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}
