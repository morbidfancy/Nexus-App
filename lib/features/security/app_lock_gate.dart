import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/security/authenticator.dart';
import '../../domain/app_lock.dart';
import '../../state/providers.dart';

/// Covers the app with a lock screen when the app lock is on: at start, and
/// when the app returns from the background after the configured timeout.
///
/// The app underneath keeps its state but is neither painted nor reachable
/// while locked.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  /// Null until the settings are loaded.
  bool? _locked;
  DateTime? _backgroundedAt;

  bool _authenticating = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  LockPrefs? get _prefs => ref.read(configProvider).value?.lock;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The system prompt (the PIN screen in particular) sends the app to the
    // background; that must not count as leaving the app.
    if (ref.read(authGuardProvider).busy) return;
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _backgroundedAt ??= ref.read(clockProvider)();
      case AppLifecycleState.resumed:
        final prefs = _prefs;
        final lock =
            prefs != null &&
            _locked == false &&
            shouldLockOnResume(
              prefs: prefs,
              backgroundedAt: _backgroundedAt,
              now: ref.read(clockProvider)(),
            );
        _backgroundedAt = null;
        if (lock) {
          setState(() => _locked = true);
          unawaited(_unlock());
        }
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _unlock() async {
    if (_authenticating) return;
    final auth = ref.read(authGuardProvider);
    setState(() {
      _authenticating = true;
      _message = null;
    });
    final AuthOutcome outcome;
    try {
      outcome = await auth.authenticate('Unlock Nexus Pulse');
    } finally {
      _authenticating = false;
    }
    if (!mounted) return;
    setState(() {
      switch (outcome) {
        case AuthOutcome.success:
          _locked = false;
        // Without a screen lock on the phone the app lock cannot protect
        // anything, and keeping the app closed would only lock the owner out.
        case AuthOutcome.unavailable:
          _locked = false;
        case AuthOutcome.lockedOut:
          _message = 'Too many attempts. Try again later.';
        case AuthOutcome.failed:
          _message = 'Not unlocked.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(configProvider);
    if (_locked == null) {
      switch (config) {
        case AsyncData(:final value):
          _locked = value.lock.enabled;
          if (_locked!) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) unawaited(_unlock());
            });
          }
        case AsyncError():
          _locked = false;
        default:
          return const ColoredBox(color: Colors.black);
      }
    }
    final locked = _locked!;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: locked,
          child: TickerMode(enabled: !locked, child: widget.child),
        ),
        if (locked)
          _LockScreen(
            busy: _authenticating,
            message: _message,
            onUnlock: () => unawaited(_unlock()),
          ),
      ],
    );
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({
    required this.busy,
    required this.message,
    required this.onUnlock,
  });

  final bool busy;
  final String? message;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 56, color: theme.hintColor),
                const SizedBox(height: 16),
                Text(
                  'Nexus Pulse is locked',
                  style: theme.textTheme.titleLarge,
                ),
                if (message != null) ...[
                  const SizedBox(height: 8),
                  Text(message!, style: TextStyle(color: theme.hintColor)),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: busy ? null : onUnlock,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Unlock'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
