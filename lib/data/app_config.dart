import '../domain/dashboard.dart';
import '../domain/monitored_host.dart';
import '../domain/service_instance.dart';
import '../domain/url_settings.dart';

/// Everything the app persists, except secrets (kept in secure storage).
class AppConfig {
  AppConfig({
    this.url = const UrlSettings(),
    this.instances = const [],
    this.hosts = const [],
    DashboardPrefs? dashboard,
  }) : dashboard = dashboard ?? DashboardPrefs.initial();

  final UrlSettings url;
  final List<ServiceInstance> instances;

  /// Hosts running the monitoring agent.
  final List<MonitoredHost> hosts;
  final DashboardPrefs dashboard;

  AppConfig copyWith({
    UrlSettings? url,
    List<ServiceInstance>? instances,
    List<MonitoredHost>? hosts,
    DashboardPrefs? dashboard,
  }) => AppConfig(
    url: url ?? this.url,
    instances: instances ?? this.instances,
    hosts: hosts ?? this.hosts,
    dashboard: dashboard ?? this.dashboard,
  );
}
