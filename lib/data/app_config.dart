import '../domain/app_lock.dart';
import '../domain/auto_profile.dart';
import '../domain/dashboard.dart';
import '../domain/monitored_host.dart';
import '../domain/profile.dart';
import '../domain/service_instance.dart';
import '../domain/url_settings.dart';

/// Everything the app persists, except secrets (kept in secure storage).
class AppConfig {
  AppConfig({
    this.url = const UrlSettings(),
    this.instances = const [],
    this.hosts = const [],
    DashboardPrefs? dashboard,
    ProfilePrefs? profiles,
    this.lock = const LockPrefs(),
    this.autoProfile = const AutoProfilePrefs(),
  }) : dashboard = dashboard ?? DashboardPrefs.initial(),
       profiles = profiles ?? ProfilePrefs.initial();

  final UrlSettings url;
  final List<ServiceInstance> instances;

  /// Hosts running the monitoring agent.
  final List<MonitoredHost> hosts;
  final DashboardPrefs dashboard;

  /// Connectivity profiles and the active one.
  final ProfilePrefs profiles;

  /// App lock; specific to this phone.
  final LockPrefs lock;

  /// Automatic Home/Remote switching; specific to this phone.
  final AutoProfilePrefs autoProfile;

  AppConfig copyWith({
    UrlSettings? url,
    List<ServiceInstance>? instances,
    List<MonitoredHost>? hosts,
    DashboardPrefs? dashboard,
    ProfilePrefs? profiles,
    LockPrefs? lock,
    AutoProfilePrefs? autoProfile,
  }) => AppConfig(
    url: url ?? this.url,
    instances: instances ?? this.instances,
    hosts: hosts ?? this.hosts,
    dashboard: dashboard ?? this.dashboard,
    profiles: profiles ?? this.profiles,
    lock: lock ?? this.lock,
    autoProfile: autoProfile ?? this.autoProfile,
  );
}
