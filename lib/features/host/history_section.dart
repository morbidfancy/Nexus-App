import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import '../../core/format.dart';
import '../../state/providers.dart';
import '../../ui/line_chart.dart';

/// CPU, memory, disk and network over the last hour, 6 hours or day, from
/// the agent's in-memory history. One chart per measure, so no chart needs
/// a second axis.
class HistorySection extends ConsumerStatefulWidget {
  const HistorySection(this.hostId, {super.key});
  final String hostId;

  @override
  ConsumerState<HistorySection> createState() => _HistorySectionState();
}

class _HistorySectionState extends ConsumerState<HistorySection> {
  String _window = '1h';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = ref.watch(hostHistoryProvider((widget.hostId, _window)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('History', style: theme.textTheme.titleMedium),
            ),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: '1h', label: Text('1h')),
                ButtonSegment(value: '6h', label: Text('6h')),
                ButtonSegment(value: '24h', label: Text('24h')),
              ],
              selected: {_window},
              onSelectionChanged: (s) => setState(() => _window = s.first),
            ),
          ],
        ),
        const SizedBox(height: 8),
        switch (history) {
          AsyncData(:final value) when value.points.isEmpty => const Text(
            'No history yet. The agent keeps one point per minute from when '
            'it starts.',
          ),
          AsyncData(:final value) => _Charts(value),
          AsyncError(:final error) => Text(
            'History unavailable: $error',
            style: TextStyle(color: theme.hintColor),
          ),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }
}

class _Charts extends StatelessWidget {
  const _Charts(this.history);
  final HostHistory history;

  @override
  Widget build(BuildContext context) {
    final times = [for (final p in history.points) p.at];
    String percent(double v) => '${v.round()}%';
    Widget chart(
      String title,
      List<ChartSeries> series,
      String Function(double) format, {
      double? yMax,
      double Function(double) niceTop = niceCeiling,
    }) {
      final latest = series.length == 1
          ? series.single.values.lastWhere((v) => v != null, orElse: () => null)
          : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              latest == null ? title : '$title · ${format(latest)}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            LineChart(
              times: times,
              series: series,
              format: format,
              yMax: yMax,
              niceTop: niceTop,
            ),
          ],
        ),
      );
    }

    ChartSeries one(String label, double? Function(HistoryPoint) f) =>
        ChartSeries(
          label: label,
          color: chartBlue,
          values: [for (final p in history.points) f(p)],
        );

    return Column(
      children: [
        chart('CPU', [one('CPU', (p) => p.cpuPercent)], percent, yMax: 100),
        chart(
          'Memory',
          [one('Memory', (p) => p.memoryPercent)],
          percent,
          yMax: 100,
        ),
        chart(
          'Fullest disk',
          [one('Disk', (p) => p.diskPercent)],
          percent,
          yMax: 100,
        ),
        chart(
          'Network per second',
          [
            one('In', (p) => p.rxBytesPerSecond),
            ChartSeries(
              label: 'Out',
              color: chartOrange,
              values: [for (final p in history.points) p.txBytesPerSecond],
            ),
          ],
          formatBytes,
          niceTop: niceBytes,
        ),
      ],
    );
  }
}
