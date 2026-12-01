import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// One line of a [LineChart]. Null values break the line.
class ChartSeries {
  const ChartSeries({
    required this.label,
    required this.color,
    required this.values,
  });

  final String label;
  final Color color;
  final List<double?> values;
}

/// Categorical colors for charts on the dark surface: slots 1 and 2 of the
/// validated reference palette (CVD and contrast checked against the app's
/// dark surface).
const chartBlue = Color(0xFF338CED);
const chartOrange = Color(0xFFE76624);

/// A small line chart over time with one y-axis: 2px lines, hairline grid,
/// a crosshair and tooltip on touch, a legend and end labels for two or more
/// series. Text uses the theme's text colors, never the series color.
class LineChart extends StatefulWidget {
  const LineChart({
    required this.times,
    required this.series,
    required this.format,
    this.yMax,
    this.niceTop = niceCeiling,
    this.height = 120,
    super.key,
  });

  final List<DateTime> times;
  final List<ChartSeries> series;

  /// Formats a value for axis labels and the tooltip.
  final String Function(double) format;

  /// Fixed top of the y-axis (100 for percentages); computed when null.
  final double? yMax;

  /// Rounds the data maximum up to the axis top when [yMax] is null.
  final double Function(double max) niceTop;
  final double height;

  @override
  State<LineChart> createState() => _LineChartState();
}

class _LineChartState extends State<LineChart> {
  int? _hover;

  double get _top {
    if (widget.yMax case final m?) return m;
    var max = 0.0;
    for (final s in widget.series) {
      for (final v in s.values) {
        if (v != null && v > max) max = v;
      }
    }
    return widget.niceTop(max);
  }

  void _pick(Offset local, double width) {
    final n = widget.times.length;
    if (n == 0) return;
    final plot = width - _ChartPainter.left - _ChartPainter.right(widget);
    final x = (local.dx - _ChartPainter.left).clamp(0, plot);
    final i = n == 1 ? 0 : (x / plot * (n - 1)).round();
    if (i != _hover) setState(() => _hover = i);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final top = _top;
    final multi = widget.series.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (multi)
          Wrap(
            spacing: 16,
            children: [
              for (final s in widget.series)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 14, height: 2, color: s.color),
                    const SizedBox(width: 6),
                    Text(s.label, style: theme.textTheme.bodySmall),
                  ],
                ),
            ],
          ),
        Semantics(
          label: _summary(),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanDown: (d) => _pick(d.localPosition, width),
                onPanUpdate: (d) => _pick(d.localPosition, width),
                onPanEnd: (_) => setState(() => _hover = null),
                onPanCancel: () => setState(() => _hover = null),
                child: SizedBox(
                  width: width,
                  height: widget.height,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _ChartPainter(
                            chart: widget,
                            top: top,
                            hover: _hover,
                            grid: scheme.outlineVariant,
                            text: scheme.onSurfaceVariant,
                            surface: theme.scaffoldBackgroundColor,
                            textStyle: theme.textTheme.labelSmall!,
                          ),
                        ),
                      ),
                      if (_hover case final i?) _tooltip(context, i, width),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _tooltip(BuildContext context, int i, double width) {
    final theme = Theme.of(context);
    final n = widget.times.length;
    final plot = width - _ChartPainter.left - _ChartPainter.right(widget);
    final x = _ChartPainter.left + (n == 1 ? 0 : plot * i / (n - 1));
    const boxWidth = 132.0;
    final left = (x + 8 + boxWidth > width) ? x - 8 - boxWidth : x + 8;
    return Positioned(
      left: left,
      top: 0,
      width: boxWidth,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                clockTime(widget.times[i]),
                style: theme.textTheme.labelSmall,
              ),
              for (final s in widget.series)
                Row(
                  children: [
                    Container(width: 8, height: 8, color: s.color),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${widget.series.length > 1 ? '${s.label} ' : ''}'
                        '${s.values[i] == null ? '–' : widget.format(s.values[i]!)}',
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// A spoken summary per series: latest, lowest and highest value.
  String _summary() => [
    for (final s in widget.series)
      if (s.values.whereType<double>().toList() case final v when v.isNotEmpty)
        '${s.label}: now ${widget.format(v.last)}, '
            'low ${widget.format(v.reduce(math.min))}, '
            'high ${widget.format(v.reduce(math.max))}',
  ].join('. ');
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.chart,
    required this.top,
    required this.hover,
    required this.grid,
    required this.text,
    required this.surface,
    required this.textStyle,
  });

  static const left = 52.0;
  static const bottom = 16.0;

  /// Room for end labels when there are several series.
  static double right(LineChart chart) => chart.series.length > 1 ? 30 : 6;

  final LineChart chart;
  final double top;
  final int? hover;
  final Color grid;
  final Color text;
  final Color surface;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTRB(
      left,
      6,
      size.width - right(chart),
      size.height - bottom,
    );
    final n = chart.times.length;
    double xAt(int i) =>
        n <= 1 ? plot.left : plot.left + plot.width * i / (n - 1);
    double yAt(double v) =>
        plot.bottom - plot.height * (top <= 0 ? 0 : (v / top).clamp(0, 1));

    // Hairline grid at 0, half and top, with y labels.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) {
      final y = plot.bottom - plot.height * f;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      _text(
        canvas,
        chart.format(top * f),
        Offset(0, y - 6),
        width: left - 6,
        align: TextAlign.right,
      );
    }
    if (n > 0) {
      _text(
        canvas,
        clockTime(chart.times.first),
        Offset(plot.left, plot.bottom + 2),
      );
      _text(
        canvas,
        clockTime(chart.times.last),
        Offset(plot.right - 40, plot.bottom + 2),
        width: 40,
        align: TextAlign.right,
      );
    }

    for (final s in chart.series) {
      final paint = Paint()
        ..color = s.color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final path = Path();
      var drawing = false;
      for (var i = 0; i < s.values.length && i < n; i++) {
        final v = s.values[i];
        if (v == null) {
          drawing = false;
          continue;
        }
        final p = Offset(xAt(i), yAt(v));
        if (drawing) {
          path.lineTo(p.dx, p.dy);
        } else {
          path.moveTo(p.dx, p.dy);
          // A lone point still shows as a short dot.
          path.lineTo(p.dx + 0.01, p.dy);
          drawing = true;
        }
      }
      canvas.drawPath(path, paint);
    }

    // End labels for several series, skipped when they would overlap.
    if (chart.series.length > 1 && n > 0) {
      final used = <double>[];
      for (final s in chart.series) {
        final last = s.values.lastWhere((v) => v != null, orElse: () => null);
        if (last == null) continue;
        final y = yAt(last);
        if (used.any((u) => (u - y).abs() < 12)) continue;
        used.add(y);
        _text(canvas, s.label, Offset(plot.right + 4, y - 6));
      }
    }

    if (hover case final i? when i < n) {
      final x = xAt(i);
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        Paint()
          ..color = text
          ..strokeWidth = 1,
      );
      for (final s in chart.series) {
        final v = i < s.values.length ? s.values[i] : null;
        if (v == null) continue;
        final c = Offset(x, yAt(v));
        canvas
          ..drawCircle(c, 6, Paint()..color = surface)
          ..drawCircle(c, 4, Paint()..color = s.color);
      }
    }
  }

  void _text(
    Canvas canvas,
    String value,
    Offset at, {
    double width = 60,
    TextAlign align = TextAlign.left,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: textStyle.copyWith(color: text),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(minWidth: width, maxWidth: width);
    painter.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.chart != chart || old.hover != hover || old.top != top;
}

/// A round axis top above [max]: 1, 2 or 5 times a power of ten.
double niceCeiling(double max) {
  if (max <= 0) return 1;
  final exp = math.pow(10, (math.log(max) / math.ln10).floor()).toDouble();
  for (final m in [1, 2, 5, 10]) {
    if (m * exp >= max) return m * exp;
  }
  return 10 * exp;
}

/// Like [niceCeiling], in the 1024-based units [formatBytes] uses, so the
/// axis reads 5.0 MB rather than 4.8 MB.
double niceBytes(double max) {
  var unit = 1.0;
  while (max / unit >= 1024) {
    unit *= 1024;
  }
  return niceCeiling(max / unit) * unit;
}

/// Local `HH:mm`.
String clockTime(DateTime t) {
  final l = t.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}
