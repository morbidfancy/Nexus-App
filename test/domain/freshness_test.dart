import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/health/health_result.dart';
import 'package:nexus_pulse/domain/freshness.dart';

final t0 = DateTime.utc(2026, 11, 30, 12);
CheckRecord ok(Duration ago) =>
    CheckRecord(const Verified(latency: Duration.zero), t0.subtract(ago));
CheckRecord down(Duration ago) =>
    CheckRecord(const Unavailable('x'), t0.subtract(ago));

void main() {
  test('freshness states', () {
    expect(freshnessOf([], now: t0), DataFreshness.unchecked);
    expect(
      freshnessOf([ok(const Duration(minutes: 1))], now: t0),
      DataFreshness.live,
    );
    expect(
      freshnessOf([ok(const Duration(minutes: 11))], now: t0),
      DataFreshness.stale,
    );
    expect(
      freshnessOf(
        [ok(const Duration(minutes: 3))],
        now: t0,
        refreshInterval: const Duration(minutes: 1),
      ),
      DataFreshness.stale,
    );
    expect(
      freshnessOf([down(Duration.zero), down(Duration.zero)], now: t0),
      DataFreshness.disconnected,
    );
    expect(
      freshnessOf([down(Duration.zero), ok(Duration.zero)], now: t0),
      DataFreshness.live,
    );
  });

  test('stale wins over disconnected for old data', () {
    expect(
      freshnessOf([down(const Duration(hours: 1))], now: t0),
      DataFreshness.stale,
    );
  });

  test('summary never claims more than was checked', () {
    expect(HealthSummary.of([]).headline, 'No services to check');
    expect(HealthSummary.of([null, null]).headline, 'Not checked yet');
    expect(
      HealthSummary.of([const Verified(latency: Duration.zero), null]).headline,
      '1 of 1 checked services answered · 1 not checked',
    );
    expect(
      HealthSummary.of([
        const Verified(latency: Duration.zero),
        const NeedsSignIn(provider: 'Authentik', latency: Duration.zero),
      ]).headline,
      'All 2 services answered',
    );
    final s = HealthSummary.of([
      const Unavailable('x'),
      const Reachable(latency: Duration.zero, detail: ''),
      null,
    ]);
    expect(s.headline, '1 of 2 checked services unavailable');
    expect(s.unchecked, 1);
  });
}
