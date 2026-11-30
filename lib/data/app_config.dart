import '../domain/service_instance.dart';
import '../domain/url_settings.dart';

/// Everything the app persists, except secrets (kept in secure storage).
class AppConfig {
  const AppConfig({this.url = const UrlSettings(), this.instances = const []});

  final UrlSettings url;
  final List<ServiceInstance> instances;

  AppConfig copyWith({UrlSettings? url, List<ServiceInstance>? instances}) =>
      AppConfig(url: url ?? this.url, instances: instances ?? this.instances);
}
