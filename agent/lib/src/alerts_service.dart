import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pulse_metrics/pulse_metrics.dart';

/// Sends one notification. Returns null on success, else a short reason
/// that never contains the topic URL or token.
typedef Notify = Future<String?> Function(
  String title,
  String message, {
  required bool urgent,
});

/// Posts to an ntfy topic: the message as the body, with Title, Priority
/// and Tags headers, and a bearer token when one is set.
Notify ntfyNotifier(
  Uri topic, {
  String? token,
  Duration timeout = const Duration(seconds: 10),
}) => (title, message, {required urgent}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.postUrl(topic).timeout(timeout);
    request.followRedirects = false;
    request.headers
      ..set('Title', title)
      ..set('Priority', urgent ? 'high' : 'default')
      ..set('Tags', urgent ? 'warning' : 'white_check_mark')
      ..contentType = ContentType.text;
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    request.add(utf8.encode(message));
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    return response.statusCode >= 200 && response.statusCode < 300
        ? null
        : 'ntfy answered HTTP ${response.statusCode}';
  } on TimeoutException {
    return 'ntfy timed out';
  } on SocketException {
    return 'Cannot connect to ntfy';
  } on HandshakeException {
    return 'TLS handshake with ntfy failed';
  } on HttpException {
    return 'HTTP error talking to ntfy';
  } finally {
    client.close(force: true);
  }
};

/// Evaluates alert rules on each snapshot and delivers notifications.
///
/// Rules are saved in `alert-rules.json` in the state directory; without
/// one the defaults apply and cannot be changed. Active alerts and history
/// are kept in memory.
class AlertService {
  AlertService({this.notify, this.stateDir, AlertEngine? engine})
    : engine = engine ?? AlertEngine();

  final Notify? notify;
  final String? stateDir;
  final AlertEngine engine;
  String? lastError;

  File? get _rulesFile =>
      stateDir == null ? null : File('$stateDir/alert-rules.json');

  bool get rulesEditable => stateDir != null;

  Future<void> load() async {
    final file = _rulesFile;
    if (file == null || !await file.exists()) return;
    try {
      engine.rules = AlertRules.fromJson(jsonDecode(await file.readAsString()));
    } on FormatException {
      stderr.writeln('alert-rules.json is unreadable; using defaults');
    }
  }

  Future<void> onSnapshot(HostSnapshot snapshot, DateTime now) async {
    for (final notice in engine.evaluate(snapshot, now)) {
      await _deliver(notice);
    }
  }

  Future<void> _deliver(AlertNotice notice) async {
    final send = notify;
    if (send == null) return;
    final error = await send(
      notice.event.kind == AlertEventKind.resolved
          ? 'Nexus: resolved'
          : 'Nexus alert',
      notice.message,
      urgent: notice.event.kind == AlertEventKind.fired,
    );
    lastError = error;
    engine.delivered(notice, error == null);
  }

  AlertsReport report() => AlertsReport(
    rules: engine.rules,
    active: engine.active,
    history: engine.history,
    deliveryConfigured: notify != null,
    lastDeliveryError: lastError,
    rulesEditable: rulesEditable,
  );

  /// Replaces the rules. Returns null on success, else why not.
  Future<String?> setRules(String? body) async {
    final file = _rulesFile;
    if (file == null) {
      return 'Rules cannot be changed: the agent has no state directory';
    }
    final Object? json;
    try {
      json = jsonDecode(body ?? '');
    } on FormatException {
      return 'Not valid JSON';
    }
    if (json is! Map) return 'Expected a JSON object';
    final rules = AlertRules.fromJson(json);
    final problem = rules.validate();
    if (problem != null) return problem;
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(rules.toJson()), flush: true);
    await tmp.rename(file.path);
    engine.rules = rules;
    return null;
  }

  /// Sends a test notification. Returns null on success, else why not.
  Future<String?> sendTest(String host, DateTime now) async {
    final send = notify;
    if (send == null) return 'Notifications are not configured on the agent';
    final error = await send(
      'Nexus test',
      '$host: test notification from Nexus Pulse',
      urgent: false,
    );
    lastError = error;
    engine.record(
      AlertEvent(
        at: now,
        kind: AlertEventKind.test,
        title: 'Test notification',
        delivered: error == null,
      ),
    );
    return error;
  }
}
