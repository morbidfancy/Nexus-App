import 'package:pulse_metrics/pulse_metrics.dart';

import '../core/monitoring/agent_client.dart';
import 'freshness.dart';

/// What the app knows about one monitored host.
class HostState {
  const HostState({
    this.snapshot,
    this.fetchedAt,
    this.error,
    this.loading = false,
    this.fromCache = false,
  });

  /// Latest snapshot received, live or from the local cache.
  final HostSnapshot? snapshot;

  /// When [snapshot] was received.
  final DateTime? fetchedAt;

  /// Error from the most recent attempt, if it failed.
  final AgentError? error;
  final bool loading;

  /// True when [snapshot] was loaded from the device cache, not this session.
  final bool fromCache;

  HostState copyWith({
    HostSnapshot? snapshot,
    DateTime? fetchedAt,
    AgentError? error,
    bool clearError = false,
    bool? loading,
    bool? fromCache,
  }) => HostState(
    snapshot: snapshot ?? this.snapshot,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    error: clearError ? null : (error ?? this.error),
    loading: loading ?? this.loading,
    fromCache: fromCache ?? this.fromCache,
  );
}

/// Freshness of host data:
/// - unchecked: never fetched and nothing cached;
/// - disconnected: the last attempt failed (cached data may still be shown);
/// - stale: data older than the stale threshold, or the agent itself stopped
///   collecting (its snapshot is older than three of its own intervals);
/// - live otherwise.
DataFreshness hostFreshness(
  HostState state, {
  required DateTime now,
  Duration? refreshInterval,
}) {
  final snapshot = state.snapshot;
  if (snapshot == null) {
    return state.error == null
        ? DataFreshness.unchecked
        : DataFreshness.disconnected;
  }
  if (state.error != null) return DataFreshness.disconnected;
  final fetched = state.fetchedAt ?? snapshot.collectedAt;
  if (state.fromCache ||
      now.difference(fetched) > staleAfter(refreshInterval)) {
    return DataFreshness.stale;
  }
  final agentLag = fetched.difference(snapshot.collectedAt);
  if (agentLag > Duration(seconds: snapshot.intervalSeconds * 3)) {
    return DataFreshness.stale;
  }
  return DataFreshness.live;
}
