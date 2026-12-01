import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_codec.dart';
import 'package:nexus_pulse/domain/app_lock.dart';
import 'package:nexus_pulse/domain/auto_profile.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 1, 10);

  group('shouldLockOnResume', () {
    test('never when disabled or never backgrounded', () {
      expect(
        shouldLockOnResume(
          prefs: const LockPrefs(),
          backgroundedAt: t0,
          now: t0.add(const Duration(hours: 1)),
        ),
        isFalse,
      );
      expect(
        shouldLockOnResume(
          prefs: const LockPrefs(enabled: true),
          backgroundedAt: null,
          now: t0,
        ),
        isFalse,
      );
    });

    test('immediately locks on any return', () {
      expect(
        shouldLockOnResume(
          prefs: const LockPrefs(enabled: true),
          backgroundedAt: t0,
          now: t0,
        ),
        isTrue,
      );
    });

    test('respects the timeout', () {
      const prefs = LockPrefs(enabled: true, timeout: LockTimeout.oneMinute);
      expect(
        shouldLockOnResume(
          prefs: prefs,
          backgroundedAt: t0,
          now: t0.add(const Duration(seconds: 59)),
        ),
        isFalse,
      );
      expect(
        shouldLockOnResume(
          prefs: prefs,
          backgroundedAt: t0,
          now: t0.add(const Duration(minutes: 1)),
        ),
        isTrue,
      );
    });
  });

  test('lock and auto profile settings survive a save', () {
    final config = AppConfig(
      lock: const LockPrefs(enabled: true, timeout: LockTimeout.fiveMinutes),
      autoProfile: const AutoProfilePrefs(
        enabled: true,
        homeProfileId: 'home',
        awayProfileId: 'travel',
      ),
    );
    final back = decodeConfig(encodeConfig(config));
    expect(back.lock.enabled, isTrue);
    expect(back.lock.timeout, LockTimeout.fiveMinutes);
    expect(back.autoProfile.enabled, isTrue);
    expect(back.autoProfile.awayProfileId, 'travel');
  });

  test('older saves default to unlocked and manual profiles', () {
    final back = decodeConfig({'schemaVersion': 1});
    expect(back.lock.enabled, isFalse);
    expect(back.autoProfile.enabled, isFalse);
    expect(
      LockPrefs.fromJson({'timeout': 'bogus'}).timeout,
      LockTimeout.immediately,
    );
  });
}
