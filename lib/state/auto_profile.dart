import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/net/home_probe.dart';
import '../data/app_config.dart';
import '../domain/auto_profile.dart';
import '../domain/integration.dart';
import '../domain/url_resolver.dart';
import 'providers.dart';

/// Tests whether Traefik answers on a LAN address; see [traefikAnswers].
typedef HomeProbe = Future<bool> Function(
  String address, {
  required int defaultPort,
  String? tlsHost,
});

final homeProbeProvider = Provider<HomeProbe>(
  (ref) =>
      (address, {required defaultPort, tlsHost}) =>
          traefikAnswers(address, defaultPort: defaultPort, tlsHost: tlsHost),
);

/// Result of the last automatic check.
class AutoProfileStatus {
  const AutoProfileStatus({required this.atHome, required this.at});

  /// Null when there was nothing to test (no Traefik LAN address).
  final bool? atHome;
  final DateTime at;
}

/// A service host name served by Traefik, used to check its certificate.
String? traefikTlsHost(
  AppConfig config,
  IntegrationRegistry registry,
  UrlResolver resolver,
) {
  for (final i in config.instances) {
    final r = resolver.resolve(
      i,
      config.url,
      const TraefikRoute(),
      integration: registry.lookup(i.integrationSlug),
    );
    if (r is ResolvedUrl &&
        r.source != UrlSource.serviceOverride &&
        r.uri.host.isNotEmpty) {
      return r.uri.host;
    }
  }
  return null;
}

/// Switches between the home and away profiles depending on whether
/// Traefik's LAN address answers. Runs on start, on return to the app and on
/// refresh, only when turned on.
class AutoProfileController extends Notifier<AutoProfileStatus?> {
  bool _running = false;

  @override
  AutoProfileStatus? build() => null;

  Future<void> evaluate() async {
    if (_running) return;
    _running = true;
    try {
      final config = await ref.read(configProvider.future);
      final prefs = config.autoProfile;
      if (!prefs.enabled) return;
      final lan = config.url.traefikAddresses['lan'];
      bool? atHome;
      if (lan != null) {
        final https = config.url.protocol == 'https';
        atHome = await ref.read(homeProbeProvider)(
          lan,
          defaultPort: https ? 443 : 80,
          tlsHost: https
              ? traefikTlsHost(
                  config,
                  ref.read(registryProvider),
                  ref.read(resolverProvider),
                )
              : null,
        );
      }
      state = AutoProfileStatus(atHome: atHome, at: ref.read(clockProvider)());
      // Settings may have changed while the check ran.
      final current = await ref.read(configProvider.future);
      if (!current.autoProfile.enabled) return;
      final target = autoProfileTarget(
        prefs: current.autoProfile,
        atHome: atHome,
        activeId: current.profiles.activeId,
        profileIds: current.profiles.profiles.map((p) => p.id),
      );
      if (target != null) {
        await ref
            .read(configProvider.notifier)
            .setActiveProfile(target, automatic: true);
      }
    } finally {
      _running = false;
    }
  }
}

final autoProfileProvider =
    NotifierProvider<AutoProfileController, AutoProfileStatus?>(
      AutoProfileController.new,
    );
