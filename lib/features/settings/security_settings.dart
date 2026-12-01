import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/security/authenticator.dart';
import '../../domain/app_lock.dart';
import '../../state/providers.dart';

/// App lock settings. Turning the lock on or off asks for the phone's
/// biometrics or screen lock first.
class SecuritySettings extends ConsumerWidget {
  const SecuritySettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(configProvider).value?.lock ?? const LockPrefs();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Security', style: Theme.of(context).textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.lock_outline),
          title: const Text('App lock'),
          subtitle: const Text(
            'Ask for fingerprint, face or the screen lock to open the app',
          ),
          value: prefs.enabled,
          onChanged: (on) => unawaited(_toggle(context, ref, prefs, on)),
        ),
        if (prefs.enabled)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Lock again'),
            trailing: DropdownButton<LockTimeout>(
              value: prefs.timeout,
              items: [
                for (final t in LockTimeout.values)
                  DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: (t) {
                if (t == null) return;
                unawaited(
                  ref
                      .read(configProvider.notifier)
                      .setLock(prefs.copyWith(timeout: t)),
                );
              },
            ),
          ),
      ],
    );
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    LockPrefs prefs,
    bool on,
  ) async {
    final guard = ref.read(authGuardProvider);
    final messenger = ScaffoldMessenger.of(context);
    if (on && !await guard.isAvailable()) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Set up a screen lock on this phone first'),
        ),
      );
      return;
    }
    final outcome = await guard.authenticate(
      on ? 'Turn on the app lock' : 'Turn off the app lock',
    );
    // Turning the lock off on a phone without a screen lock is allowed: the
    // lock could not protect anything there anyway.
    final allowed =
        outcome == AuthOutcome.success ||
        (!on && outcome == AuthOutcome.unavailable);
    if (!allowed) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            outcome == AuthOutcome.lockedOut
                ? 'Too many attempts. Try again later.'
                : 'App lock not changed',
          ),
        ),
      );
      return;
    }
    await ref
        .read(configProvider.notifier)
        .setLock(prefs.copyWith(enabled: on));
  }
}
