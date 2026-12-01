import '../core/net/url_validation.dart';
import '../domain/app_lock.dart';
import '../domain/auto_profile.dart';
import '../domain/dashboard.dart';
import '../domain/monitored_host.dart';
import '../domain/profile.dart';
import '../domain/service_instance.dart';
import '../domain/slug.dart';
import '../domain/url_settings.dart';
import 'app_config.dart';

/// Version written by this build.
const currentSchemaVersion = 1;

/// The stored config was written by a newer app version. The stored data is
/// left untouched so a downgrade never destroys it.
class UnsupportedConfigVersion implements Exception {
  UnsupportedConfigVersion(this.version);
  final int version;
  @override
  String toString() =>
      'Saved settings use format v$version, newer than this app supports '
      '(v$currentSchemaVersion). Update the app.';
}

Map<String, Object?> encodeConfig(AppConfig config) => {
  'schemaVersion': currentSchemaVersion,
  'url': config.url.toJson(),
  'instances': [for (final i in config.instances) i.toJson()],
  'hosts': [for (final h in config.hosts) h.toJson()],
  'dashboard': config.dashboard.toJson(),
  'profiles': config.profiles.toJson(),
  'lock': config.lock.toJson(),
  'autoProfile': config.autoProfile.toJson(),
};

/// Decodes and migrates stored JSON. Invalid parts are dropped, never fatal.
/// User-configured URLs are always carried forward.
AppConfig decodeConfig(Object? json) {
  if (json is! Map) return AppConfig();
  final version = json['schemaVersion'];
  if (version == null) return _migrateLegacy(json);
  if (version is! int) return AppConfig();
  if (version > currentSchemaVersion) throw UnsupportedConfigVersion(version);
  return _decodeV1(json);
}

AppConfig _decodeV1(Map<Object?, Object?> json) {
  final raw = json['instances'];
  final seen = <String>{};
  final instances = <ServiceInstance>[];
  if (raw is List) {
    for (final item in raw) {
      final inst = ServiceInstance.fromJson(item);
      if (inst != null && seen.add(inst.id)) instances.add(inst);
    }
  }
  return AppConfig(
    url: UrlSettings.fromJson(json['url']),
    instances: instances,
    hosts: _decodeHosts(json['hosts']),
    dashboard: DashboardPrefs.fromJson(json['dashboard']),
    profiles: ProfilePrefs.fromJson(json['profiles']),
    lock: LockPrefs.fromJson(json['lock']),
    autoProfile: AutoProfilePrefs.fromJson(json['autoProfile']),
  );
}

/// Migrates the pre-versioned prototype format:
/// `{"services": {"radarr": {"enabled", "localUrl", "remoteUrl", "useRemote"}}}`.
///
/// A saved remote URL becomes the service-specific URL override (highest
/// precedence), and a saved local URL becomes a LAN endpoint. Nothing the user
/// typed is discarded, and no generated URL replaces it.
AppConfig _migrateLegacy(Map<Object?, Object?> json) {
  final services = json['services'];
  if (services is! Map) return AppConfig();
  final instances = <ServiceInstance>[];
  for (final entry in services.entries) {
    final id = entry.key;
    final value = entry.value;
    if (id is! String || value is! Map) continue;
    final slug = normalizeSlug(id);
    if (slug.isEmpty) continue;
    String? url(String key) {
      final v = value[key];
      if (v is! String) return null;
      final n = normalizeServiceUrl(v);
      return n.isEmpty ? null : n;
    }

    final remote = url('remoteUrl');
    final local = url('localUrl');
    if (remote == null && local == null && value['enabled'] != true) continue;
    instances.add(
      ServiceInstance(
        id: slug,
        integrationSlug: slug,
        displayName: slug,
        slug: slug,
        urlOverride: remote,
        privateEndpoints: [
          if (local != null) PrivateEndpoint(kind: NetworkKind.lan, url: local),
        ],
      ),
    );
  }
  return AppConfig(instances: instances);
}

List<MonitoredHost> _decodeHosts(Object? raw) {
  if (raw is! List) return const [];
  final seen = <String>{};
  return [
    for (final h in raw.map(MonitoredHost.fromJson))
      if (h != null && seen.add(h.id)) h,
  ];
}
