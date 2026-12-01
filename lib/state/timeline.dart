import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/config_repository.dart';
import '../domain/timeline.dart';
import 'providers.dart';

/// Storage for the timeline. Overridden in `main` with persistent storage.
final timelineStoreProvider = Provider<KeyValueStore>((ref) => InMemoryStore());

const _key = 'nexus_pulse.timeline';

final timelineProvider = NotifierProvider<Timeline, List<TimelineEvent>>(
  Timeline.new,
);

class Timeline extends Notifier<List<TimelineEvent>> {
  bool _loaded = false;

  @override
  List<TimelineEvent> build() => const [];

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final raw = await ref.read(timelineStoreProvider).read(_key);
    if (raw == null) return;
    try {
      final json = jsonDecode(raw);
      if (json is List) {
        state = appendEvents(state, [
          for (final e in json.map(TimelineEvent.fromJson)) ?e,
        ]);
      }
    } on FormatException {
      // An unreadable timeline is not worth failing over; start fresh.
    }
  }

  Future<void> add(Iterable<TimelineEvent> events) async {
    if (events.isEmpty) return;
    await load();
    state = appendEvents(state, events);
    await ref
        .read(timelineStoreProvider)
        .write(_key, jsonEncode([for (final e in state) e.toJson()]));
  }

  Future<void> record(EventKind kind, String subject, [String detail = '']) =>
      add([
        TimelineEvent(
          at: ref.read(clockProvider)().toUtc(),
          kind: kind,
          subject: subject,
          detail: detail,
        ),
      ]);

  Future<void> clear() async {
    state = const [];
    await ref.read(timelineStoreProvider).remove(_key);
  }
}
