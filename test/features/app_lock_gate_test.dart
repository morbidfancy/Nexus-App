import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pulse/core/security/authenticator.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_repository.dart';
import 'package:nexus_pulse/domain/app_lock.dart';
import 'package:nexus_pulse/features/security/app_lock_gate.dart';
import 'package:nexus_pulse/state/providers.dart';

class FakeAuth implements Authenticator {
  AuthOutcome next = AuthOutcome.success;
  int calls = 0;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<AuthOutcome> authenticate(String reason) async {
    calls++;
    return next;
  }
}

Future<void> pumpGate(
  WidgetTester tester,
  FakeAuth auth,
  LockPrefs lock, {
  DateTime Function()? clock,
}) async {
  final store = InMemoryStore();
  await ConfigRepository(store).save(AppConfig(lock: lock));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        configRepositoryProvider.overrideWithValue(ConfigRepository(store)),
        authenticatorProvider.overrideWithValue(auth),
        if (clock != null) clockProvider.overrideWithValue(clock),
      ],
      child: const MaterialApp(
        home: AppLockGate(child: Scaffold(body: Text('secret content'))),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no lock screen when the lock is off', (tester) async {
    final auth = FakeAuth();
    await pumpGate(tester, auth, const LockPrefs());
    expect(find.text('secret content'), findsOneWidget);
    expect(auth.calls, 0);
  });

  testWidgets('asks to unlock at start and opens on success', (tester) async {
    final auth = FakeAuth();
    await pumpGate(tester, auth, const LockPrefs(enabled: true));
    expect(auth.calls, 1);
    expect(find.text('secret content'), findsOneWidget);
    expect(find.text('Nexus Pulse is locked'), findsNothing);
  });

  testWidgets('stays locked when authentication fails', (tester) async {
    final auth = FakeAuth()..next = AuthOutcome.failed;
    await pumpGate(tester, auth, const LockPrefs(enabled: true));
    expect(find.text('Nexus Pulse is locked'), findsOneWidget);
    expect(find.text('secret content'), findsNothing);
    expect(find.text('Not unlocked.'), findsOneWidget);

    auth.next = AuthOutcome.success;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('secret content'), findsOneWidget);
  });

  testWidgets('locks again after the timeout in the background', (
    tester,
  ) async {
    final auth = FakeAuth();
    var now = DateTime.utc(2026, 12, 1, 10);
    await pumpGate(
      tester,
      auth,
      const LockPrefs(enabled: true, timeout: LockTimeout.oneMinute),
      clock: () => now,
    );
    expect(find.text('secret content'), findsOneWidget);

    // A short trip to the background does not lock.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    now = now.add(const Duration(seconds: 30));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(auth.calls, 1);

    // A longer one does, and asks again.
    auth.next = AuthOutcome.failed;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    now = now.add(const Duration(minutes: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(auth.calls, 2);
    expect(find.text('Nexus Pulse is locked'), findsOneWidget);
  });

  testWidgets('a phone without a screen lock is not locked out', (
    tester,
  ) async {
    final auth = FakeAuth()..next = AuthOutcome.unavailable;
    await pumpGate(tester, auth, const LockPrefs(enabled: true));
    expect(find.text('secret content'), findsOneWidget);
  });
}
