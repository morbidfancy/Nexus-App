import '../core/health/health_result.dart';

/// A check result and when it was taken.
class CheckRecord {
  const CheckRecord(this.result, this.at);
  final HealthResult result;
  final DateTime at;
}

enum DataFreshness {
  /// Nothing has been checked yet.
  unchecked('Not checked yet'),

  /// Recent results.
  live('Live'),

  /// The newest result is older than the stale threshold.
  stale('Stale'),

  /// Every service failed to answer, which usually means the phone has no
  /// route to Nexus (offline, VPN down) rather than every service being down.
  disconnected('Disconnected');

  const DataFreshness(this.label);
  final String label;
}

/// Results older than this count as stale: twice the refresh interval, or
/// ten minutes when refreshing manually.
Duration staleAfter(Duration? refreshInterval) =>
    refreshInterval == null ? const Duration(minutes: 10) : refreshInterval * 2;

DataFreshness freshnessOf(
  Iterable<CheckRecord> records, {
  required DateTime now,
  Duration? refreshInterval,
}) {
  final list = records.toList();
  if (list.isEmpty) return DataFreshness.unchecked;
  final newest = list.map((r) => r.at).reduce((a, b) => a.isAfter(b) ? a : b);
  if (now.difference(newest) > staleAfter(refreshInterval)) {
    return DataFreshness.stale;
  }
  if (list.every((r) => r.result is Unavailable)) {
    return DataFreshness.disconnected;
  }
  return DataFreshness.live;
}

/// Counts of the latest result for each checked address.
class HealthSummary {
  const HealthSummary({
    this.verified = 0,
    this.reachable = 0,
    this.needsSignIn = 0,
    this.unavailable = 0,
    this.unchecked = 0,
  });

  final int verified;
  final int reachable;
  final int needsSignIn;
  final int unavailable;
  final int unchecked;

  int get checked => verified + reachable + needsSignIn + unavailable;
  int get total => checked + unchecked;
  int get up => verified + reachable + needsSignIn;

  static HealthSummary of(Iterable<HealthResult?> results) {
    var v = 0, r = 0, s = 0, u = 0, n = 0;
    for (final result in results) {
      switch (result) {
        case null:
          n++;
        case Verified():
          v++;
        case Reachable():
          r++;
        case NeedsSignIn():
          s++;
        case Unavailable() || Unconfigured():
          u++;
      }
    }
    return HealthSummary(
      verified: v,
      reachable: r,
      needsSignIn: s,
      unavailable: u,
      unchecked: n,
    );
  }

  /// One-line status, never claiming more than was checked.
  String get headline {
    if (total == 0) return 'No services to check';
    if (checked == 0) return 'Not checked yet';
    if (unavailable == 0) {
      return unchecked == 0
          ? 'All $checked services answered'
          : '$up of $checked checked services answered · $unchecked not checked';
    }
    return '$unavailable of $checked checked services unavailable';
  }
}
