import 'package:local_auth/local_auth.dart';

/// Outcome of an unlock attempt.
enum AuthOutcome {
  success,
  failed,

  /// The phone has no screen lock or biometrics set up.
  unavailable,

  /// Too many attempts; the system blocks authentication for a while.
  lockedOut,
}

/// Device authentication (biometrics or the screen lock PIN, pattern or
/// password). An interface so tests need no platform channel.
abstract interface class Authenticator {
  Future<bool> isAvailable();
  Future<AuthOutcome> authenticate(String reason);
}

class DeviceAuthenticator implements Authenticator {
  DeviceAuthenticator([LocalAuthentication? auth])
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _auth.isDeviceSupported();
    } on Exception {
      return false;
    }
  }

  @override
  Future<AuthOutcome> authenticate(String reason) async {
    try {
      // Device credentials are allowed so the phone's PIN works when
      // biometrics fail or are not enrolled.
      final ok = await _auth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
      return ok ? AuthOutcome.success : AuthOutcome.failed;
    } on LocalAuthException catch (e) {
      return switch (e.code) {
        LocalAuthExceptionCode.noCredentialsSet ||
        LocalAuthExceptionCode.noBiometricHardware ||
        LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable ||
        LocalAuthExceptionCode.noBiometricsEnrolled ||
        LocalAuthExceptionCode.uiUnavailable => AuthOutcome.unavailable,
        LocalAuthExceptionCode.temporaryLockout ||
        LocalAuthExceptionCode.biometricLockout => AuthOutcome.lockedOut,
        _ => AuthOutcome.failed,
      };
    } on Exception {
      return AuthOutcome.failed;
    }
  }
}

/// Runs authentications one at a time and tells the app lock while one is in
/// progress: the system prompt sends the app to the background, which must
/// not count as leaving the app.
class AuthGuard {
  AuthGuard(this._auth);
  final Authenticator _auth;
  bool _busy = false;

  bool get busy => _busy;

  Future<bool> isAvailable() => _auth.isAvailable();

  Future<AuthOutcome> authenticate(String reason) async {
    if (_busy) return AuthOutcome.failed;
    _busy = true;
    try {
      return await _auth.authenticate(reason);
    } finally {
      _busy = false;
    }
  }
}
