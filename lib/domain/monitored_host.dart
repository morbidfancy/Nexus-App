import 'package:pulse_metrics/pulse_metrics.dart';

import 'service_instance.dart';

/// A host running the Nexus Pulse monitoring agent. The agent is reached over
/// a private endpoint only; its token lives in secure storage, never here.
class MonitoredHost {
  const MonitoredHost({
    required this.id,
    required this.name,
    required this.kind,
    required this.url,
    this.hostId,
    this.deviceId,
    this.scopes = const {Scope.metrics, Scope.containers},
  });

  final String id;
  final String name;

  /// Private network used to reach the agent.
  final NetworkKind kind;

  /// Agent base URL, for example `http://100.64.0.5:9465`.
  final String url;

  /// Host identity pinned at pairing. Readings from any other host are
  /// refused. Null for hosts added with a static token.
  final String? hostId;

  /// This phone's device id on the agent, when paired.
  final String? deviceId;

  /// What the agent allows this phone to read.
  final Set<Scope> scopes;

  bool get isPaired => deviceId != null;

  /// Secure-storage name of the agent token.
  static const tokenSecret = 'agentToken';

  MonitoredHost copyWith({String? name, NetworkKind? kind, String? url}) =>
      MonitoredHost(
        id: id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        url: url ?? this.url,
        hostId: hostId,
        deviceId: deviceId,
        scopes: scopes,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'url': url,
    if (hostId != null) 'hostId': hostId,
    if (deviceId != null) 'deviceId': deviceId,
    'scopes': [for (final s in scopes) s.name],
  };

  static MonitoredHost? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final kind = NetworkKind.fromName(json['kind']);
    final url = json['url'];
    if (id is! String || id.isEmpty || kind == null) return null;
    if (url is! String || Uri.tryParse(url)?.host.isEmpty != false) return null;
    return MonitoredHost(
      id: id,
      name: name is String && name.trim().isNotEmpty ? name.trim() : id,
      kind: kind,
      url: url,
      hostId: json['hostId'] is String ? json['hostId'] as String : null,
      deviceId: json['deviceId'] is String ? json['deviceId'] as String : null,
      scopes: json.containsKey('scopes')
          ? Scope.parseList(json['scopes'])
          : const {Scope.metrics, Scope.containers},
    );
  }
}
