import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

void main() {
  test('reads Host() names from router rules only', () {
    final hosts = traefikHostsFromLabels({
      'traefik.enable': 'true',
      'traefik.http.routers.app.rule': 'Host(`App.example.com`) || Host(`alt.example.com`) && PathPrefix(`/x`)',
      'traefik.http.routers.api.rule': 'Host(`a.example.com`, "b.example.com")',
      'traefik.http.routers.re.rule': 'HostRegexp(`{sub:[a-z]+}.example.com`)',
      'traefik.tcp.routers.db.rule': 'HostSNI(`db.example.com`)',
      'traefik.http.services.app.loadbalancer.server.port': '8080',
      'com.example.secret': 'Host(`leak.example.com`)',
    });
    expect(hosts, [
      'a.example.com',
      'alt.example.com',
      'app.example.com',
      'b.example.com',
    ]);
  });

  test('nothing when Traefik is disabled or names are not plain hosts', () {
    expect(
      traefikHostsFromLabels({
        'traefik.enable': 'false',
        'traefik.http.routers.app.rule': 'Host(`app.example.com`)',
      }),
      isEmpty,
    );
    expect(
      traefikHostsFromLabels({
        'traefik.http.routers.app.rule':
            'Host(`*.example.com`) || Host(`localhost`) || Host(`a.b:8080`)',
      }),
      isEmpty,
    );
  });

  test('route hosts survive JSON and invalid ones are dropped', () {
    final json = {
      'name': 'grafana',
      'state': 'running',
      'routeHosts': ['grafana.example.com', 'bad host', 3],
    };
    expect(ContainerInfo.fromJson(json)!.routeHosts, ['grafana.example.com']);
    final c = ContainerInfo.fromJson(json)!;
    expect(ContainerInfo.fromJson(c.toJson())!.routeHosts, c.routeHosts);
  });
}
