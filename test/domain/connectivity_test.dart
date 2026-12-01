import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/domain/connectivity.dart';
import 'package:nexus_pulse/domain/freshness.dart';
import 'package:nexus_pulse/domain/profile.dart';
import 'package:nexus_pulse/domain/service_instance.dart';
import 'package:nexus_pulse/domain/url_resolver.dart';
import 'package:nexus_pulse/domain/url_settings.dart';

const settings = UrlSettings(baseDomain: 'example.com');
final t = DateTime.utc(2026, 12, 1);
const radarr = ServiceInstance(
  id: 'radarr',
  integrationSlug: 'radarr',
  displayName: 'Radarr',
  slug: 'radarr',
  privateEndpoints: [
    PrivateEndpoint(kind: NetworkKind.lan, url: 'http://192.168.1.5:7878'),
    PrivateEndpoint(kind: NetworkKind.tailscale, url: 'http://100.64.0.5:7878'),
  ],
);

CheckRecord up(int ms) => CheckRecord(
  Reachable(
    latency: Duration(milliseconds: ms),
    detail: '',
  ),
  t,
);
CheckRecord down() => CheckRecord(const Unavailable('x'), t);

void main() {
  test('candidates follow the profile order', () {
    final home = profileCandidates(radarr, settings, homeProfile);
    expect(home.map((u) => u.uri.host), [
      '192.168.1.5',
      '100.64.0.5',
      'radarr.example.com',
    ]);
    final remote = profileCandidates(radarr, settings, remoteProfile);
    expect(remote.map((u) => u.uri.host), ['100.64.0.5']);
  });

  test('a profile without the route never yields a public address', () {
    const bare = ServiceInstance(
      id: 'q',
      integrationSlug: 'qui',
      displayName: 'QUI',
      slug: 'qui',
    );
    expect(profileCandidates(bare, settings, remoteProfile), isEmpty);
    expect(
      chooseEndpoint(
        bare,
        profileCandidates(bare, settings, remoteProfile),
        const {},
      ),
      isNull,
    );
  });

  test('choice: first confirmed candidate, with fallback flags', () {
    final candidates = profileCandidates(radarr, settings, homeProfile);
    final unchecked = chooseEndpoint(radarr, candidates, const {})!;
    expect(unchecked.url.uri.host, '192.168.1.5');
    expect(unchecked.confirmed, isFalse);
    expect(unchecked.isFallback, isFalse);

    final viaTailscale = chooseEndpoint(radarr, candidates, {
      Uri.parse('http://192.168.1.5:7878'): down(),
      Uri.parse('http://100.64.0.5:7878'): up(40),
    })!;
    expect(viaTailscale.url.uri.host, '100.64.0.5');
    expect(viaTailscale.isFallback, isTrue);
    expect(viaTailscale.usesPublicRoute, isFalse);

    final viaRoute = chooseEndpoint(radarr, candidates, {
      Uri.parse('http://192.168.1.5:7878'): down(),
      Uri.parse('http://100.64.0.5:7878'): down(),
      Uri.parse('https://radarr.example.com/'): up(90),
    })!;
    expect(
      viaRoute.usesPublicRoute,
      isTrue,
      reason: 'route used although private endpoints exist',
    );
  });

  test('stats per connectivity with median latency', () {
    final stats = connectivityStats(
      instances: [radarr],
      settings: settings,
      profile: homeProfile,
      checks: {
        Uri.parse('http://192.168.1.5:7878'): up(10),
        Uri.parse('http://100.64.0.5:7878'): down(),
      },
      lookup: (_) => null,
    );
    final lan = stats.firstWhere(
      (s) => s.connectivity == const PrivateConnection(NetworkKind.lan),
    );
    expect(lan.reachable, 1);
    expect(lan.medianLatency, const Duration(milliseconds: 10));
    final ts = stats.firstWhere(
      (s) => s.connectivity == const PrivateConnection(NetworkKind.tailscale),
    );
    expect(ts.checked, 1);
    expect(ts.reachable, 0);
    final route = stats.firstWhere(
      (s) => s.connectivity == const TraefikRoute(),
    );
    expect(route.endpoints, 1);
    expect(route.checked, 0);
  });
}
