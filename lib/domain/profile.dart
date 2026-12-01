import 'service_instance.dart';
import 'url_resolver.dart';

/// Notification preference stored per profile; alerts arrive in M7.
enum NotificationPreference {
  all('All alerts'),
  criticalOnly('Critical only'),
  none('None');

  const NotificationPreference(this.label);
  final String label;
}

String connectivityKey(Connectivity c) => switch (c) {
  TraefikRoute() => 'route',
  TraefikVia(:final kind) => 'route-via:${kind.name}',
  DirectConnection() => 'direct',
  PrivateConnection(:final kind) => 'private:${kind.name}',
};

Connectivity? connectivityFromKey(Object? key) => switch (key) {
  'route' => const TraefikRoute(),
  'direct' => const DirectConnection(),
  final String k when k.startsWith('route-via:') =>
    switch (NetworkKind.fromName(k.substring('route-via:'.length))) {
      final NetworkKind kind => TraefikVia(kind),
      null => null,
    },
  final String k when k.startsWith('private:') => switch (NetworkKind.fromName(
    k.substring('private:'.length),
  )) {
    final NetworkKind kind => PrivateConnection(kind),
    null => null,
  },
  _ => null,
};

String connectivityLabel(Connectivity c) => switch (c) {
  TraefikRoute() => 'Traefik route (may be public)',
  TraefikVia(:final kind) => 'Traefik over ${kind.label}',
  DirectConnection() => 'Direct IP and port',
  PrivateConnection(:final kind) => kind.label,
};

/// Every connectivity a profile can list.
final allConnectivities = <Connectivity>[
  for (final k in NetworkKind.values) PrivateConnection(k),
  const TraefikVia(NetworkKind.tailscale),
  const TraefikVia(NetworkKind.lan),
  const TraefikVia(NetworkKind.wireguard),
  const DirectConnection(),
  const TraefikRoute(),
];

/// A named situation (Home, Remote, Hospital, Travel) with its own
/// connectivity order, visible services, dashboard layout and notification
/// preference. A profile never holds or changes credentials.
class NexusProfile {
  const NexusProfile({
    required this.id,
    required this.name,
    required this.order,
    this.dashboardLayoutId,
    this.hiddenInstanceIds = const {},
    this.notifications = NotificationPreference.all,
  });

  final String id;
  final String name;

  /// Connectivities to try, in order. Anything not listed is never used, so a
  /// public route is only ever tried when the profile lists it.
  final List<Connectivity> order;

  /// Layout to switch to when this profile is selected; null keeps the
  /// current one.
  final String? dashboardLayoutId;
  final Set<String> hiddenInstanceIds;
  final NotificationPreference notifications;

  bool get allowsPublicRoute => order.contains(const TraefikRoute());

  bool allowsKind(NetworkKind kind) => order.contains(PrivateConnection(kind));

  NexusProfile copyWith({
    String? name,
    List<Connectivity>? order,
    Object? dashboardLayoutId = _unset,
    Set<String>? hiddenInstanceIds,
    NotificationPreference? notifications,
  }) => NexusProfile(
    id: id,
    name: name ?? this.name,
    order: order ?? this.order,
    dashboardLayoutId: identical(dashboardLayoutId, _unset)
        ? this.dashboardLayoutId
        : dashboardLayoutId as String?,
    hiddenInstanceIds: hiddenInstanceIds ?? this.hiddenInstanceIds,
    notifications: notifications ?? this.notifications,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'order': [for (final c in order) connectivityKey(c)],
    if (dashboardLayoutId != null) 'dashboardLayout': dashboardLayoutId,
    'hidden': hiddenInstanceIds.toList()..sort(),
    'notifications': notifications.name,
  };

  static NexusProfile? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String) return null;
    final order = <Connectivity>[];
    final raw = json['order'];
    final previous = _previousDefaults[id];
    if (previous != null &&
        raw is List &&
        raw.length == previous.length &&
        [for (var i = 0; i < raw.length; i++) raw[i] == previous[i]]
            .every((x) => x)) {
      order.addAll((id == 'home' ? homeProfile : remoteProfile).order);
    } else if (raw is List) {
      for (final k in raw) {
        final c = connectivityFromKey(k);
        if (c != null && !order.contains(c)) order.add(c);
      }
    }
    final hidden = json['hidden'];
    final layout = json['dashboardLayout'];
    return NexusProfile(
      id: id,
      name: name.trim().isEmpty ? 'Profile' : name.trim(),
      order: order,
      dashboardLayoutId: layout is String ? layout : null,
      hiddenInstanceIds: {
        if (hidden is List)
          for (final h in hidden)
            if (h is String) h,
      },
      notifications:
          NotificationPreference.values
              .where((n) => n.name == json['notifications'])
              .firstOrNull ??
          NotificationPreference.all,
    );
  }
}

const _unset = Object();

const homeProfile = NexusProfile(
  id: 'home',
  name: 'Home',
  order: [
    PrivateConnection(NetworkKind.lan),
    TraefikVia(NetworkKind.lan),
    PrivateConnection(NetworkKind.tailscale),
    TraefikVia(NetworkKind.tailscale),
    PrivateConnection(NetworkKind.wireguard),
    DirectConnection(),
    TraefikRoute(),
  ],
);

const remoteProfile = NexusProfile(
  id: 'remote',
  name: 'Remote',
  order: [
    PrivateConnection(NetworkKind.tailscale),
    TraefikVia(NetworkKind.tailscale),
    PrivateConnection(NetworkKind.wireguard),
    TraefikVia(NetworkKind.wireguard),
    PrivateConnection(NetworkKind.pangolin),
    PrivateConnection(NetworkKind.twingate),
  ],
);

/// Default orders shipped before "Traefik over …" existed. A saved default
/// profile with exactly this order is upgraded to the current default.
const _previousDefaults = {
  'home': [
    'private:lan',
    'private:tailscale',
    'private:wireguard',
    'direct',
    'route',
  ],
  'remote': [
    'private:tailscale',
    'private:wireguard',
    'private:pangolin',
    'private:twingate',
  ],
};

class ProfilePrefs {
  ProfilePrefs({required List<NexusProfile> profiles, required String activeId})
    : profiles = profiles.isEmpty
          ? const [homeProfile, remoteProfile]
          : profiles,
      activeId =
          (profiles.isEmpty ? const [homeProfile, remoteProfile] : profiles)
              .any((p) => p.id == activeId)
          ? activeId
          : (profiles.isEmpty ? homeProfile.id : profiles.first.id);

  factory ProfilePrefs.initial() => ProfilePrefs(
    profiles: const [homeProfile, remoteProfile],
    activeId: 'home',
  );

  final List<NexusProfile> profiles;
  final String activeId;

  NexusProfile get active => profiles.firstWhere((p) => p.id == activeId);

  ProfilePrefs select(String id) =>
      ProfilePrefs(profiles: profiles, activeId: id);

  ProfilePrefs replace(NexusProfile p) => ProfilePrefs(
    profiles: [for (final x in profiles) x.id == p.id ? p : x],
    activeId: activeId,
  );

  /// Adds a copy of the active profile named [name] and selects it.
  ProfilePrefs duplicateActive(String name) {
    final ids = profiles.map((p) => p.id).toSet();
    var n = profiles.length + 1;
    while (ids.contains('profile-$n')) {
      n++;
    }
    final copy = NexusProfile(
      id: 'profile-$n',
      name: name.trim().isEmpty ? 'Profile $n' : name.trim(),
      order: active.order,
      dashboardLayoutId: active.dashboardLayoutId,
      hiddenInstanceIds: active.hiddenInstanceIds,
      notifications: active.notifications,
    );
    return ProfilePrefs(profiles: [...profiles, copy], activeId: copy.id);
  }

  /// The last profile cannot be removed.
  ProfilePrefs remove(String id) {
    if (profiles.length <= 1) return this;
    final rest = profiles.where((p) => p.id != id).toList();
    return ProfilePrefs(
      profiles: rest,
      activeId: activeId == id ? rest.first.id : activeId,
    );
  }

  Map<String, Object?> toJson() => {
    'active': activeId,
    'profiles': [for (final p in profiles) p.toJson()],
  };

  static ProfilePrefs fromJson(Object? json) {
    if (json is! Map) return ProfilePrefs.initial();
    final seen = <String>{};
    final raw = json['profiles'];
    final profiles = <NexusProfile>[
      if (raw is List)
        for (final p in raw.map(NexusProfile.fromJson))
          if (p != null && seen.add(p.id)) p,
    ];
    final active = json['active'];
    return ProfilePrefs(
      profiles: profiles,
      activeId: active is String ? active : '',
    );
  }
}
