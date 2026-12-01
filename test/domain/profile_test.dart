import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_codec.dart';
import 'package:nexus_pulse/domain/profile.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';

void main() {
  test('defaults: Home may use the route, Remote is private only', () {
    final p = ProfilePrefs.initial();
    expect(p.profiles.map((x) => x.name), ['Home', 'Remote']);
    expect(homeProfile.allowsPublicRoute, isTrue);
    expect(remoteProfile.allowsPublicRoute, isFalse);
    expect(remoteProfile.allowsKind(NetworkKind.lan), isFalse);
    expect(remoteProfile.allowsKind(NetworkKind.tailscale), isTrue);
  });

  test('round trip through the config codec', () {
    var prefs = ProfilePrefs.initial().duplicateActive('Hospital');
    prefs = prefs.replace(
      prefs.active.copyWith(
        order: const [PrivateConnection(NetworkKind.tailscale), TraefikRoute()],
        hiddenInstanceIds: {'radarr'},
        dashboardLayoutId: 'layout-2',
        notifications: NotificationPreference.criticalOnly,
      ),
    );
    final back = decodeConfig(encodeConfig(AppConfig(profiles: prefs)))
        .profiles;
    expect(back.active.name, 'Hospital');
    expect(back.active.order, const [
      PrivateConnection(NetworkKind.tailscale),
      TraefikRoute(),
    ]);
    expect(back.active.hiddenInstanceIds, {'radarr'});
    expect(back.active.dashboardLayoutId, 'layout-2');
    expect(back.active.notifications, NotificationPreference.criticalOnly);
  });

  test('older configs get the default profiles', () {
    final c = decodeConfig({'schemaVersion': 1, 'instances': <Object>[]});
    expect(c.profiles.active.id, 'home');
  });

  test('untrusted profile data is sanitized', () {
    final p = ProfilePrefs.fromJson({
      'active': 'nope',
      'profiles': [
        {
          'id': 'a',
          'name': ' ',
          'order': ['private:tailscale', 'private:bogus', 'route', 'route', 7],
          'notifications': 'loud',
        },
        {'id': 'a', 'name': 'dup'},
        {'name': 'no id'},
      ],
    });
    expect(p.profiles.length, 1);
    expect(p.activeId, 'a');
    expect(p.active.name, 'Profile');
    expect(p.active.order, const [
      PrivateConnection(NetworkKind.tailscale),
      TraefikRoute(),
    ]);
    expect(p.active.notifications, NotificationPreference.all);
  });

  test('the last profile cannot be removed', () {
    final one = ProfilePrefs(profiles: const [homeProfile], activeId: 'home');
    expect(one.remove('home').profiles.length, 1);
    final two = ProfilePrefs.initial();
    expect(two.remove('home').activeId, 'remote');
  });
}
