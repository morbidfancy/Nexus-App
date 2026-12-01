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
  }) : dashboard = dashboard ?? DashboardPrefs.initial(),
       profiles = profiles ?? ProfilePrefs.initial();

  final UrlSettings url;
  final List<ServiceInstance> instances;

  /// Hosts running the monitoring agent.
  final List<MonitoredHost> hosts;
  final DashboardPrefs dashboard;

  /// Connectivity profiles and the active one.
  final ProfilePrefs profiles;

  AppConfig copyWith({
    UrlSettings? url,
    List<ServiceInstance>? instances,
    List<MonitoredHost>? hosts,
    DashboardPrefs? dashboard,
    ProfilePrefs? profiles,
  }) => AppConfig(
    url: url ?? this.url,
    instances: instances ?? this.instances,
    hosts: hosts ?? this.hosts,
    dashboard: dashboard ?? this.dashboard,
    profiles: profiles ?? this.profiles,
  );
}
