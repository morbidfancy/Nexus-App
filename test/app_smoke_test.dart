import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/app/app.dart';

void main() {
  testWidgets('app boots on the dashboard and switches tabs', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: NexusPulseApp()));
    await tester.pumpAndSettle();
    expect(find.text('Dashboard'), findsWidgets);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('URL defaults and profile import.'), findsOneWidget);
  });
}
