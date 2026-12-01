/// Automatic profile switching: when Traefik's LAN address answers, the phone
/// is at home; otherwise it is away. No location permission is involved.
class AutoProfilePrefs {
  const AutoProfilePrefs({
    this.enabled = false,
    this.homeProfileId = 'home',
    this.awayProfileId = 'remote',
  });

  final bool enabled;
  final String homeProfileId;
  final String awayProfileId;

  AutoProfilePrefs copyWith({
    bool? enabled,
    String? homeProfileId,
    String? awayProfileId,
  }) => AutoProfilePrefs(
    enabled: enabled ?? this.enabled,
    homeProfileId: homeProfileId ?? this.homeProfileId,
    awayProfileId: awayProfileId ?? this.awayProfileId,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'home': homeProfileId,
    'away': awayProfileId,
  };

  static AutoProfilePrefs fromJson(Object? json) {
    if (json is! Map) return const AutoProfilePrefs();
    final home = json['home'];
    final away = json['away'];
    return AutoProfilePrefs(
      enabled: json['enabled'] == true,
      homeProfileId: home is String && home.isNotEmpty ? home : 'home',
      awayProfileId: away is String && away.isNotEmpty ? away : 'remote',
    );
  }
}

/// The profile to switch to, or null to stay on [activeId].
///
/// [atHome] is null when there is nothing to test (no LAN address for
/// Traefik), in which case nothing changes. Profiles that no longer exist are
/// ignored.
String? autoProfileTarget({
  required AutoProfilePrefs prefs,
  required bool? atHome,
  required String activeId,
  required Iterable<String> profileIds,
}) {
  if (!prefs.enabled || atHome == null) return null;
  final target = atHome ? prefs.homeProfileId : prefs.awayProfileId;
  if (target == activeId || !profileIds.contains(target)) return null;
  return target;
}
