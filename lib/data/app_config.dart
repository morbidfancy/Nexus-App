import '../domain/dashboard.dart';
import '../domain/service_instance.dart';
import '../domain/url_settings.dart';

/// Everything the app persists, except secrets (kept in secure storage).
class AppConfig {
  AppConfig({
    this.url = const UrlSettings(),
    this.instances = const [],
    DashboardPrefs? dashboard,
  }) : dashboard = dashboard ?? DashboardPrefs.initial();

  final UrlSettings url;
  final List<ServiceInstance> instances;
  final DashboardPrefs dashboard;

  AppConfig copyWith({
    UrlSettings? url,
    List<ServiceInstance>? instances,
    DashboardPrefs? dashboard,
  }) => AppConfig(
    url: url ?? this.url,
    instances: instances ?? this.instances,
    dashboard: dashboard ?? this.dashboard,
  );
}
