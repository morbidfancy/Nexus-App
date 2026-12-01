import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/monitoring/agent_client.dart';
import 'package:nexus_pulse/domain/freshness.dart';
import 'package:nexus_pulse/domain/host_status.dart';

import '../support/fixtures.dart';

final t0 = DateTime.utc(2026, 12, 1, 10);
const err = AgentError(AgentErrorKind.unreachable, 'x');

void main() {
  test('unchecked, live, stale and disconnected', () {
    expect(hostFreshness(const HostState(), now: t0), DataFreshness.unchecked);
    expect(
      hostFreshness(const HostState(error: err), now: t0),
      DataFreshness.disconnected,
    );

    final live = HostState(
      snapshot: sampleSnapshot(at: t0),
      fetchedAt: t0,
    );
    expect(
      hostFreshness(live, now: t0.add(const Duration(minutes: 1))),
      DataFreshness.live,
    );
    expect(
      hostFreshness(live, now: t0.add(const Duration(minutes: 11))),
      DataFreshness.stale,
    );
    expect(
      hostFreshness(
        live,
        now: t0.add(const Duration(minutes: 3)),
        refreshInterval: const Duration(minutes: 1),
      ),
      DataFreshness.stale,
    );
    expect(
      hostFreshness(live.copyWith(error: err), now: t0),
      DataFreshness.disconnected,
    );
  });

  test('cached data is never shown as live', () {
    final cached = HostState(
      snapshot: sampleSnapshot(at: t0),
      fetchedAt: t0,
      fromCache: true,
    );
    expect(hostFreshness(cached, now: t0), DataFreshness.stale);
  });

  test('an agent that stopped collecting is stale even if it answers', () {
    final stuck = HostState(
      snapshot: sampleSnapshot(at: t0.subtract(const Duration(minutes: 5))),
      fetchedAt: t0,
    );
    expect(hostFreshness(stuck, now: t0), DataFreshness.stale);
  });
}
