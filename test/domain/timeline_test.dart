import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/domain/timeline.dart';

final t = DateTime.utc(2026, 12, 1);

void main() {
  test('only transitions are recorded', () {
    List<TimelineEvent> ev(bool? prev, bool now) => transitionEvents(
      previous: prev,
      now: now,
      at: t,
      subject: 'QUI',
      downKind: EventKind.serviceDown,
      upKind: EventKind.serviceUp,
      detail: 'Timed out',
    );
    expect(ev(null, true), isEmpty);
    expect(ev(null, false).single.kind, EventKind.serviceDown);
    expect(ev(true, true), isEmpty);
    expect(ev(true, false).single.detail, 'Timed out');
    expect(ev(false, true).single.kind, EventKind.serviceUp);
  });

  test('container changes between readings', () {
    final e = containerEvents(
      previous: {'radarr': 'ok', 'jellyfin': 'ok', 'job': 'stopped'},
      current: {
        'radarr': 'unhealthy',
        'jellyfin': 'ok',
        'job': 'ok',
        'new': 'stopped',
      },
      at: t,
      hostName: 'Nexus',
    );
    expect(
      e.map((x) => '${x.subject}:${x.kind.name}'),
      unorderedEquals(['radarr:containerUnhealthy', 'job:containerRecovered']),
    );
  });

  test('newest first, capped, and JSON round trip', () {
    final events = [
      for (var i = 0; i < 10; i++)
        TimelineEvent(
          at: t.add(Duration(minutes: i)),
          kind: EventKind.serviceDown,
          subject: 's$i',
        ),
    ];
    final kept = appendEvents(const [], events, cap: 3);
    expect(kept.map((e) => e.subject), ['s9', 's8', 's7']);
    final back = TimelineEvent.fromJson(kept.first.toJson())!;
    expect(back.subject, 's9');
    expect(TimelineEvent.fromJson({'kind': 'bogus'}), isNull);
  });
}
