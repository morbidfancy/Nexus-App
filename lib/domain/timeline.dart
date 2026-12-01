/// Something that happened, shown in the activity timeline.
enum EventKind {
  serviceDown('Service unavailable', true),
  serviceUp('Service back', false),
  hostOffline('Host unreachable', true),
  hostOnline('Host back', false),
  containerStopped('Container stopped', true),
  containerUnhealthy('Container unhealthy', true),
  containerRecovered('Container recovered', false),
  profileSwitched('Profile switched', false),
  hostPaired('Device paired', false),
  hostRemoved('Host removed', false),
  configImported('Configuration imported', false);

  const EventKind(this.label, this.isProblem);
  final String label;
  final bool isProblem;
}

class TimelineEvent {
  const TimelineEvent({
    required this.at,
    required this.kind,
    required this.subject,
    this.detail = '',
  });

  final DateTime at;
  final EventKind kind;
  final String subject;
  final String detail;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'kind': kind.name,
    'subject': subject,
    if (detail.isNotEmpty) 'detail': detail,
  };

  static TimelineEvent? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    final kind = EventKind.values
        .where((k) => k.name == json['kind'])
        .firstOrNull;
    final subject = json['subject'];
    if (at == null || kind == null || subject is! String) return null;
    return TimelineEvent(
      at: at.toUtc(),
      kind: kind,
      subject: subject,
      detail: json['detail'] is String ? json['detail'] as String : '',
    );
  }
}

/// Keeps the newest [cap] events, newest first.
List<TimelineEvent> appendEvents(
  List<TimelineEvent> current,
  Iterable<TimelineEvent> added, {
  int cap = 500,
}) {
  final all = [...added, ...current]..sort((a, b) => b.at.compareTo(a.at));
  return all.take(cap).toList();
}

/// Events for transitions only. [previous] null means "not observed yet":
/// a first observation that is up records nothing; one that is down does.
List<TimelineEvent> transitionEvents({
  required bool? previous,
  required bool now,
  required DateTime at,
  required String subject,
  required EventKind downKind,
  required EventKind upKind,
  String detail = '',
}) {
  if (previous == now) return const [];
  if (previous == null && now) return const [];
  return [
    TimelineEvent(
      at: at,
      kind: now ? upKind : downKind,
      subject: subject,
      detail: now ? '' : detail,
    ),
  ];
}

/// Container problems that appeared between two readings of one host.
List<TimelineEvent> containerEvents({
  required Map<String, String> previous,
  required Map<String, String> current,
  required DateTime at,
  required String hostName,
}) {
  // Values: 'stopped', 'unhealthy' or 'ok'.
  final out = <TimelineEvent>[];
  for (final e in current.entries) {
    final before = previous[e.key];
    if (before == null || before == e.value) continue;
    final kind = switch (e.value) {
      'stopped' => EventKind.containerStopped,
      'unhealthy' => EventKind.containerUnhealthy,
      _ => EventKind.containerRecovered,
    };
    out.add(
      TimelineEvent(at: at, kind: kind, subject: e.key, detail: 'on $hostName'),
    );
  }
  return out;
}
