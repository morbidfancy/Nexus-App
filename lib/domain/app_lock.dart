/// How long the app may stay in the background before it locks again.
enum LockTimeout {
  immediately(Duration.zero, 'Immediately'),
  oneMinute(Duration(minutes: 1), 'After 1 minute'),
  fiveMinutes(Duration(minutes: 5), 'After 5 minutes');

  const LockTimeout(this.duration, this.label);
  final Duration duration;
  final String label;

  static LockTimeout fromName(Object? name) => LockTimeout.values.firstWhere(
    (t) => t.name == name,
    orElse: () => LockTimeout.immediately,
  );
}

/// App lock settings. They belong to this phone and are never imported.
class LockPrefs {
  const LockPrefs({
    this.enabled = false,
    this.timeout = LockTimeout.immediately,
  });

  final bool enabled;
  final LockTimeout timeout;

  LockPrefs copyWith({bool? enabled, LockTimeout? timeout}) => LockPrefs(
    enabled: enabled ?? this.enabled,
    timeout: timeout ?? this.timeout,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'timeout': timeout.name,
  };

  static LockPrefs fromJson(Object? json) {
    if (json is! Map) return const LockPrefs();
    return LockPrefs(
      enabled: json['enabled'] == true,
      timeout: LockTimeout.fromName(json['timeout']),
    );
  }
}

/// Whether the app must lock when it returns to the foreground after being in
/// the background since [backgroundedAt].
bool shouldLockOnResume({
  required LockPrefs prefs,
  required DateTime? backgroundedAt,
  required DateTime now,
}) {
  if (!prefs.enabled || backgroundedAt == null) return false;
  return now.difference(backgroundedAt) >= prefs.timeout.duration;
}
