import 'containers.dart';
import 'metric.dart';
import 'snapshot.dart';

/// What the agent alerts on. Thresholds are percentages; null turns a rule
/// off.
class AlertRules {
  const AlertRules({
    this.diskPercent = 90,
    this.memoryPercent = 90,
    this.swapPercent,
    this.containerStopped = true,
    this.containerUnhealthy = true,
    this.sustainMinutes = 5,
    this.mutedContainers = const {},
  });

  final int? diskPercent;
  final int? memoryPercent;
  final int? swapPercent;

  /// A container that was running and stopped.
  final bool containerStopped;
  final bool containerUnhealthy;

  /// How long a threshold or unhealthy state must last before it alerts,
  /// so short spikes stay quiet. Stopped containers alert at once.
  final int sustainMinutes;

  /// Container names never alerted on.
  final Set<String> mutedContainers;

  static bool _validPercent(int? v) => v == null || (v >= 50 && v <= 99);

  /// Null when valid, otherwise the problem.
  String? validate() {
    if (!_validPercent(diskPercent) ||
        !_validPercent(memoryPercent) ||
        !_validPercent(swapPercent)) {
      return 'Thresholds must be 50-99%';
    }
    if (sustainMinutes < 0 || sustainMinutes > 60) {
      return 'Duration must be 0-60 minutes';
    }
    if (mutedContainers.length > 200) return 'Too many muted containers';
    return null;
  }

  AlertRules copyWith({
    Object? diskPercent = _unset,
    Object? memoryPercent = _unset,
    Object? swapPercent = _unset,
    bool? containerStopped,
    bool? containerUnhealthy,
    int? sustainMinutes,
    Set<String>? mutedContainers,
  }) => AlertRules(
    diskPercent: diskPercent == _unset ? this.diskPercent : diskPercent as int?,
    memoryPercent: memoryPercent == _unset
        ? this.memoryPercent
        : memoryPercent as int?,
    swapPercent: swapPercent == _unset ? this.swapPercent : swapPercent as int?,
    containerStopped: containerStopped ?? this.containerStopped,
    containerUnhealthy: containerUnhealthy ?? this.containerUnhealthy,
    sustainMinutes: sustainMinutes ?? this.sustainMinutes,
    mutedContainers: mutedContainers ?? this.mutedContainers,
  );

  Map<String, Object?> toJson() => {
    'diskPercent': diskPercent,
    'memoryPercent': memoryPercent,
    'swapPercent': swapPercent,
    'containerStopped': containerStopped,
    'containerUnhealthy': containerUnhealthy,
    'sustainMinutes': sustainMinutes,
    'mutedContainers': mutedContainers.toList()..sort(),
  };

  /// Parses untrusted JSON; missing or invalid fields take defaults.
  static AlertRules fromJson(Object? json) {
    if (json is! Map) return const AlertRules();
    const d = AlertRules();
    int? percent(String key, int? fallback) {
      if (!json.containsKey(key)) return fallback;
      final v = json[key];
      if (v == null) return null;
      return v is int && _validPercent(v) ? v : fallback;
    }

    final sustain = json['sustainMinutes'];
    final muted = json['mutedContainers'];
    return AlertRules(
      diskPercent: percent('diskPercent', d.diskPercent),
      memoryPercent: percent('memoryPercent', d.memoryPercent),
      swapPercent: percent('swapPercent', d.swapPercent),
      containerStopped: json['containerStopped'] is bool
          ? json['containerStopped'] as bool
          : d.containerStopped,
      containerUnhealthy: json['containerUnhealthy'] is bool
          ? json['containerUnhealthy'] as bool
          : d.containerUnhealthy,
      sustainMinutes: sustain is int && sustain >= 0 && sustain <= 60
          ? sustain
          : d.sustainMinutes,
      mutedContainers: {
        if (muted is List)
          for (final m in muted.take(200))
            if (m is String && m.isNotEmpty && m.length <= 128) m,
      },
    );
  }
}

const _unset = Object();

/// A problem that is currently true.
class ActiveAlert {
  const ActiveAlert({
    required this.key,
    required this.title,
    required this.since,
  });

  /// Stable identity, for example `disk:/srv` or `stopped:radarr`.
  final String key;
  final String title;
  final DateTime since;

  Map<String, Object?> toJson() => {
    'key': key,
    'title': title,
    'since': since.toUtc().toIso8601String(),
  };

  static ActiveAlert? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = asString(json['key']);
    final title = asString(json['title']);
    final since = DateTime.tryParse(asString(json['since']) ?? '');
    if (key == null || title == null || since == null) return null;
    return ActiveAlert(key: key, title: title, since: since);
  }
}

enum AlertEventKind { fired, resolved, suppressed, test }

/// Something the alert engine did, kept in the alert history.
class AlertEvent {
  const AlertEvent({
    required this.at,
    required this.kind,
    required this.title,
    this.key,
    this.delivered,
  });

  final DateTime at;
  final AlertEventKind kind;
  final String title;
  final String? key;

  /// Whether the notification reached ntfy; null when none was attempted.
  final bool? delivered;

  AlertEvent withDelivery(bool ok) =>
      AlertEvent(at: at, kind: kind, title: title, key: key, delivered: ok);

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'kind': kind.name,
    'title': title,
    'key': ?key,
    'delivered': ?delivered,
  };

  static AlertEvent? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse(asString(json['at']) ?? '');
    final kind = AlertEventKind.values
        .where((k) => k.name == json['kind'])
        .firstOrNull;
    final title = asString(json['title']);
    if (at == null || kind == null || title == null) return null;
    final delivered = json['delivered'];
    return AlertEvent(
      at: at,
      kind: kind,
      title: title,
      key: asString(json['key']),
      delivered: delivered is bool ? delivered : null,
    );
  }
}

/// `GET /v1/alerts`: rules, what is active, recent events and whether
/// notifications are set up.
class AlertsReport {
  const AlertsReport({
    required this.rules,
    required this.active,
    required this.history,
    required this.deliveryConfigured,
    this.lastDeliveryError,
    this.rulesEditable = false,
  });

  final AlertRules rules;
  final List<ActiveAlert> active;

  /// Newest first.
  final List<AlertEvent> history;
  final bool deliveryConfigured;
  final String? lastDeliveryError;

  /// False when the agent has no state directory to save rules in.
  final bool rulesEditable;

  Map<String, Object?> toJson() => {
    'rules': rules.toJson(),
    'active': [for (final a in active) a.toJson()],
    'history': [for (final e in history) e.toJson()],
    'delivery': {
      'configured': deliveryConfigured,
      'lastError': ?lastDeliveryError,
    },
    'rulesEditable': rulesEditable,
  };

  static AlertsReport? fromJson(Object? json) {
    if (json is! Map) return null;
    final delivery = json['delivery'];
    final active = json['active'];
    final history = json['history'];
    return AlertsReport(
      rules: AlertRules.fromJson(json['rules']),
      active: [
        if (active is List)
          for (final a in active.map(ActiveAlert.fromJson)) ?a,
      ],
      history: [
        if (history is List)
          for (final e in history.map(AlertEvent.fromJson)) ?e,
      ],
      deliveryConfigured: delivery is Map && delivery['configured'] == true,
      lastDeliveryError: delivery is Map
          ? asString(delivery['lastError'])
          : null,
      rulesEditable: json['rulesEditable'] == true,
    );
  }
}

/// A notification to send.
class AlertNotice {
  const AlertNotice(this.event, this.message);
  final AlertEvent event;
  final String message;
}

/// Turns snapshots into alerts: thresholds must hold for the sustain time,
/// each alert notifies once when it starts and once when it ends, and at
/// most [burstLimit] notifications go out per [burstWindow]; the rest are
/// summarized in one message when room frees up.
class AlertEngine {
  AlertEngine({
    this.rules = const AlertRules(),
    this.burstLimit = 6,
    this.burstWindow = const Duration(minutes: 10),
    this.historyLimit = 200,
  });

  AlertRules rules;
  final int burstLimit;
  final Duration burstWindow;
  final int historyLimit;

  final _pendingSince = <String, DateTime>{};
  final _active = <String, ActiveAlert>{};
  final _history = <AlertEvent>[];
  final _sent = <DateTime>[];
  final _stopped = <String>{};
  Map<String, bool>? _wasRunning;
  int _suppressed = 0;

  List<ActiveAlert> get active =>
      _active.values.toList()..sort((a, b) => a.since.compareTo(b.since));

  /// Newest first.
  List<AlertEvent> get history => _history.reversed.toList();

  /// Records [event] in the history.
  void record(AlertEvent event) {
    _history.add(event);
    if (_history.length > historyLimit) _history.removeAt(0);
  }

  /// Marks the delivery result of a notice returned by [evaluate].
  void delivered(AlertNotice notice, bool ok) {
    final i = _history.lastIndexOf(notice.event);
    if (i >= 0) _history[i] = notice.event.withDelivery(ok);
  }

  /// Problems in [s] right now: key → title.
  Map<String, String> _conditions(HostSnapshot s) {
    final out = <String, String>{};
    final mem = s.memory;
    final total = mem.totalBytes.valueOrNull;
    final used = mem.usedBytes.valueOrNull;
    if (rules.memoryPercent case final limit?
        when total != null && used != null && total > 0) {
      final p = used * 100 / total;
      if (p >= limit) out['memory'] = 'Memory ${p.round()}% used';
    }
    final swapTotal = mem.swapTotalBytes.valueOrNull;
    final swapUsed = mem.swapUsedBytes.valueOrNull;
    if (rules.swapPercent case final limit?
        when swapTotal != null && swapUsed != null && swapTotal > 0) {
      final p = swapUsed * 100 / swapTotal;
      if (p >= limit) out['swap'] = 'Swap ${p.round()}% used';
    }
    if (rules.diskPercent case final limit?) {
      for (final m in s.storage.valueOrNull ?? const <MountUsage>[]) {
        if (m.totalBytes <= 0) continue;
        final p = m.usedBytes * 100 / m.totalBytes;
        if (p >= limit) {
          out['disk:${m.mountPoint}'] =
              'Disk ${m.mountPoint} ${p.round()}% full';
        }
      }
    }
    final containers = s.containers.valueOrNull;
    if (containers != null) {
      _trackStopped(containers);
      for (final c in containers) {
        if (rules.mutedContainers.contains(c.name)) continue;
        if (rules.containerUnhealthy && c.isUnhealthy) {
          out['unhealthy:${c.name}'] = 'Container ${c.name} unhealthy';
        }
        if (rules.containerStopped && _stopped.contains(c.name)) {
          out['stopped:${c.name}'] = 'Container ${c.name} stopped';
        }
      }
    }
    return out;
  }

  /// A container alerts as stopped only after it was seen running, so
  /// one-shot jobs that exit on schedule from the start stay quiet.
  void _trackStopped(List<ContainerInfo> containers) {
    final now = {for (final c in containers) c.name: c.isRunning};
    final before = _wasRunning;
    if (before != null) {
      for (final MapEntry(key: name, value: running) in now.entries) {
        if (running) {
          _stopped.remove(name);
        } else if (before[name] == true) {
          _stopped.add(name);
        }
      }
    }
    // A removed container is no longer stopped; it is gone.
    _stopped.removeWhere((n) => !now.containsKey(n));
    _wasRunning = now;
  }

  /// Updates alerts from [s] and returns the notifications to send.
  List<AlertNotice> evaluate(HostSnapshot s, DateTime now) {
    final host = s.host.hostname.valueOrNull ?? 'host';
    final current = _conditions(s);
    final sustain = Duration(minutes: rules.sustainMinutes);
    final notices = <AlertNotice>[];

    for (final MapEntry(key: key, value: title) in current.entries) {
      if (_active.containsKey(key)) continue;
      final since = _pendingSince.putIfAbsent(key, () => now);
      final immediate = key.startsWith('stopped:');
      if (!immediate && now.difference(since) < sustain) continue;
      _active[key] = ActiveAlert(key: key, title: title, since: since);
      notices.add(
        _notice(
          AlertEvent(
            at: now,
            kind: AlertEventKind.fired,
            title: title,
            key: key,
          ),
          '$host: $title',
        ),
      );
    }
    _pendingSince.removeWhere((k, _) => !current.containsKey(k));
    for (final key in _active.keys.toList()) {
      if (current.containsKey(key)) continue;
      final alert = _active.remove(key)!;
      notices.add(
        _notice(
          AlertEvent(
            at: now,
            kind: AlertEventKind.resolved,
            title: 'Resolved: ${alert.title}',
            key: key,
          ),
          '$host: resolved: ${alert.title}',
        ),
      );
    }
    return _limit(notices, now);
  }

  AlertNotice _notice(AlertEvent e, String message) {
    record(e);
    return AlertNotice(e, message);
  }

  List<AlertNotice> _limit(List<AlertNotice> notices, DateTime now) {
    _sent.removeWhere((t) => now.difference(t) >= burstWindow);
    final out = <AlertNotice>[];
    if (_suppressed > 0 && _sent.length < burstLimit) {
      final e = AlertEvent(
        at: now,
        kind: AlertEventKind.suppressed,
        title: '$_suppressed alerts were not sent during a burst',
      );
      record(e);
      out.add(
        AlertNotice(e, '${e.title}. Open Nexus Pulse for the full list.'),
      );
      _sent.add(now);
      _suppressed = 0;
    }
    for (final n in notices) {
      if (_sent.length < burstLimit) {
        out.add(n);
        _sent.add(now);
      } else {
        _suppressed++;
      }
    }
    return out;
  }
}
