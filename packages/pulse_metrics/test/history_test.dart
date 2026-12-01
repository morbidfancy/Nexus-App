import 'package:pulse_metrics/pulse_metrics.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 1);

HistoryPoint p(int minute, {double? cpu}) => HistoryPoint(
  at: t0.add(Duration(minutes: minute)),
  cpuPercent: cpu,
);

void main() {
  test('buffer keeps one point per interval and drops the oldest', () {
    final b = HistoryBuffer(capacity: 3);
    b.add(p(0, cpu: 1));
    b.add(HistoryPoint(at: t0.add(const Duration(seconds: 10)), cpuPercent: 9));
    for (var m = 1; m <= 3; m++) {
      b.add(p(m, cpu: m.toDouble()));
    }
    expect(b.points.map((x) => x.cpuPercent), [1, 2, 3]);
  });

  test('query limits the window and downsamples by averaging', () {
    final b = HistoryBuffer();
    for (var m = 0; m < 120; m++) {
      b.add(p(m, cpu: m.toDouble()));
    }
    final now = t0.add(const Duration(minutes: 119));
    // Minutes 59..119: 61 points in buckets of 3, the last one alone.
    final hour = b.query(const Duration(hours: 1), now, maxPoints: 30);
    expect(hour.points.length, 21);
    expect(hour.stepSeconds, 180);
    expect(hour.points.first.cpuPercent, 60); // average of 59, 60, 61
    expect(hour.points.last.cpuPercent, 119);
    expect(hour.points.last.at, now);
  });

  test('null values are skipped inside a bucket', () {
    final out = downsample([p(0, cpu: 4), p(1), p(2), p(3)], 2);
    expect(out.map((x) => x.cpuPercent), [4, null]);
  });

  test('JSON round trip keeps nulls and refuses bad times', () {
    final h = HostHistory(stepSeconds: 60, points: [p(0, cpu: 12.345), p(1)]);
    final back = HostHistory.fromJson(h.toJson())!;
    expect(back.points.map((x) => x.cpuPercent), [12.35, null]);
    expect(back.points.last.at, t0.add(const Duration(minutes: 1)));
    expect(
      HostHistory.fromJson({
        't': ['x'],
      }),
      isNull,
    );
    // A column of the wrong length reads as missing, not misaligned.
    final short = HostHistory.fromJson({
      't': [1, 2],
      'cpu': [5],
    })!;
    expect(short.points.map((x) => x.cpuPercent), [null, null]);
  });
}
