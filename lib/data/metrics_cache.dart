import 'dart:convert';

import 'package:pulse_metrics/pulse_metrics.dart';

import 'config_repository.dart';

/// The last snapshot per host, kept on the device so the dashboard can show
/// it (marked stale) when Nexus is unreachable.
class MetricsCache {
  MetricsCache(this._store);
  final KeyValueStore _store;

  static String _key(String hostId) => 'nexus_pulse.metrics.$hostId';

  Future<void> save(String hostId, HostSnapshot snapshot, DateTime fetchedAt) =>
      _store.write(
        _key(hostId),
        jsonEncode({
          'fetchedAt': fetchedAt.toUtc().toIso8601String(),
          'snapshot': snapshot.toJson(),
        }),
      );

  Future<void> delete(String hostId) => _store.remove(_key(hostId));

  /// Returns null when nothing usable is cached.
  Future<({HostSnapshot snapshot, DateTime fetchedAt})?> load(
    String hostId,
  ) async {
    final raw = await _store.read(_key(hostId));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final at = DateTime.tryParse('${json['fetchedAt']}');
      if (at == null) return null;
      return (snapshot: HostSnapshot.fromJson(json['snapshot']), fetchedAt: at);
    } on FormatException {
      return null;
    } on UnsupportedSnapshotVersion {
      return null;
    }
  }
}
