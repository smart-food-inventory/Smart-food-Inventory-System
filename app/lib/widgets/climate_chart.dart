import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';
import '../utils/climate_series.dart';

/// A line graph of one climate reading, drawn with a CustomPainter.
///
/// Each run in [segments] is its own line, so a gap in the data is a gap in
/// the graph. Touch or drag to see the value and time of the nearest point.
///
/// With a [threshold], a dashed line is drawn there and points above it are
/// drawn in the warning colour. With [safeBand] the area at or below the
/// threshold is shaded green.
class ClimateChart extends StatefulWidget {
  const ClimateChart({
    super.key,
    required this.segments,
    required this.from,
    required this.to,
    required this.scale,
    required this.xTicks,
    required this.range,
    required this.format,
    this.color = Ft.green,
    this.threshold,
    this.thresholdLabel,
    this.safeBand = false,
    this.height = 200,
    this.semanticLabel,
  });

  final List<List<SeriesPoint>> segments;

  /// The time span on the x axis.
  final DateTime from;
  final DateTime to;

  /// The y axis.
  final NiceScale scale;
  final List<TimeTick> xTicks;
  final ClimateRange range;

  /// Text for a value in the tooltip, e.g. "38.2°F".
  final String Function(double value) format;

  final Color color;
  final double? threshold;
  final String? thresholdLabel;
  final bool safeBand;
  final double height;
  final String? semanticLabel;

  @override
  State<ClimateChart> createState() => _ClimateChartState();
}

class _ClimateChartState extends State<ClimateChart> {
  SeriesPoint? _selected;

  @override
  void didUpdateWidget(ClimateChart old) {
    super.didUpdateWidget(old);
    if (old.range != widget.range) _selected = null;
  }

  void _pick(double dx, double width, {bool toggle = false}) {
    final plot = _Plot(
      Size(width, widget.height),
      widget.from,
      widget.to,
      widget.scale,
    );
    SeriesPoint? best;
    var bestDistance = double.infinity;
    for (final segment in widget.segments) {
      for (final p in segment) {
        final d = (plot.x(p.time) - dx).abs();
        if (d < bestDistance) {
          best = p;
          bestDistance = d;
        }
      }
    }
    setState(() {
      _selected = toggle && identical(best, _selected) ? null : best;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: widget.semanticLabel,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _pick(d.localPosition.dx, width, toggle: true),
              onHorizontalDragStart: (d) => _pick(d.localPosition.dx, width),
              onHorizontalDragUpdate: (d) => _pick(d.localPosition.dx, width),
              child: CustomPaint(
                key: const Key('climate_chart_paint'),
                size: Size(width, widget.height),
                painter: _ClimatePainter(
                  segments: widget.segments,
                  from: widget.from,
                  to: widget.to,
                  scale: widget.scale,
                  xTicks: widget.xTicks,
                  color: widget.color,
                  threshold: widget.threshold,
                  thresholdLabel: widget.thresholdLabel,
                  safeBand: widget.safeBand,
                  selected: _selected,
                  selectedText: _selected == null
                      ? null
                      : widget.format(_selected!.value),
                  selectedTime: _selected == null
                      ? null
                      : tooltipTime(widget.range, _selected!.time),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Where the plot sits inside the canvas and how values map to pixels.
class _Plot {
  _Plot(this.size, this.from, this.to, this.scale)
    : rect = Rect.fromLTRB(40, 12, size.width - 12, size.height - 28);

  final Size size;
  final DateTime from;
  final DateTime to;
  final NiceScale scale;
  final Rect rect;

  double x(DateTime t) {
    final span = to.difference(from).inMilliseconds;
    if (span <= 0) return rect.left;
    final f = t.difference(from).inMilliseconds / span;
    return rect.left + rect.width * f.clamp(0.0, 1.0);
  }

  double y(double v) {
    final span = scale.max - scale.min;
    if (span <= 0) return rect.bottom;
    final f = (v - scale.min) / span;
    return rect.bottom - rect.height * f.clamp(0.0, 1.0);
  }
}

class _ClimatePainter extends CustomPainter {
  _ClimatePainter({
    required this.segments,
    required this.from,
    required this.to,
    required this.scale,
    required this.xTicks,
    required this.color,
    required this.threshold,
    required this.thresholdLabel,
    required this.safeBand,
    required this.selected,
    required this.selectedText,
    required this.selectedTime,
  });

  final List<List<SeriesPoint>> segments;
  final DateTime from;
  final DateTime to;
  final NiceScale scale;
  final List<TimeTick> xTicks;
  final Color color;
  final double? threshold;
  final String? thresholdLabel;
  final bool safeBand;
  final SeriesPoint? selected;
  final String? selectedText;
  final String? selectedTime;

  static const _axisStyle = TextStyle(
    fontFamily: Ft.fontFamily,
    fontSize: 10.5,
    fontWeight: FontWeight.w600,
    color: Ft.muted,
  );

  TextPainter _text(String s, TextStyle style) => TextPainter(
    text: TextSpan(text: s, style: style),
    textDirection: TextDirection.ltr,
  )..layout();

  String _tick(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  bool _warm(double v) => threshold != null && v > threshold!;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = _Plot(size, from, to, scale);
    final r = plot.rect;

    // Shaded safe area, at or below the threshold.
    final th = threshold;
    if (safeBand && th != null && th > scale.min) {
      final top = plot.y(math.min(th, scale.max));
      canvas.drawRect(
        Rect.fromLTRB(r.left, top, r.right, r.bottom),
        Paint()..color = Ft.green.withValues(alpha: 0.09),
      );
    }

    // Horizontal grid and y labels.
    final grid = Paint()
      ..color = Ft.border
      ..strokeWidth = 1;
    for (final t in scale.ticks) {
      final y = plot.y(t);
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), grid);
      final label = _text(_tick(t), _axisStyle);
      label.paint(
        canvas,
        Offset(r.left - 8 - label.width, y - label.height / 2),
      );
    }

    // Time labels.
    for (final t in xTicks) {
      final x = plot.x(t.time);
      canvas.drawLine(Offset(x, r.bottom), Offset(x, r.bottom + 4), grid);
      final label = _text(t.label, _axisStyle);
      final left = (x - label.width / 2)
          .clamp(0.0, math.max(0.0, size.width - label.width))
          .toDouble();
      label.paint(canvas, Offset(left, r.bottom + 8));
    }

    // Fill and line, clipped to the plot.
    canvas.save();
    canvas.clipRect(r.inflate(4));
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.24), color.withValues(alpha: 0.0)],
      ).createShader(r);
    for (final s in segments) {
      if (s.length < 2) continue;
      final path = Path()..moveTo(plot.x(s.first.time), plot.y(s.first.value));
      for (final p in s.skip(1)) {
        path.lineTo(plot.x(p.time), plot.y(p.value));
      }
      path
        ..lineTo(plot.x(s.last.time), r.bottom)
        ..lineTo(plot.x(s.first.time), r.bottom)
        ..close();
      canvas.drawPath(path, fill);
    }

    // Dashed threshold line.
    if (th != null && th >= scale.min && th <= scale.max) {
      final y = plot.y(th);
      final dash = Paint()
        ..color = Ft.warn
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      final line = Path()
        ..moveTo(r.left, y)
        ..lineTo(r.right, y);
      for (final m in line.computeMetrics()) {
        for (var d = 0.0; d < m.length; d += 9) {
          canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), dash);
        }
      }
      final tag = thresholdLabel;
      if (tag != null) {
        final label = _text(
          tag,
          _axisStyle.copyWith(color: Ft.warn, fontWeight: FontWeight.w700),
        );
        label.paint(
          canvas,
          Offset(r.right - label.width - 2, y - label.height - 2),
        );
      }
    }

    final base = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final warn = Paint()
      ..color = Ft.warn
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final s in segments) {
      if (s.length == 1) {
        canvas.drawCircle(
          Offset(plot.x(s.first.time), plot.y(s.first.value)),
          3,
          Paint()..color = _warm(s.first.value) ? Ft.warn : color,
        );
        continue;
      }
      for (var i = 0; i + 1 < s.length; i++) {
        final a = Offset(plot.x(s[i].time), plot.y(s[i].value));
        final b = Offset(plot.x(s[i + 1].time), plot.y(s[i + 1].value));
        final aw = _warm(s[i].value);
        final bw = _warm(s[i + 1].value);
        if (aw == bw) {
          canvas.drawLine(a, b, aw ? warn : base);
        } else {
          // Crosses the threshold: colour each side.
          final f = (th! - s[i].value) / (s[i + 1].value - s[i].value);
          final mid = Offset.lerp(a, b, f)!;
          canvas.drawLine(a, mid, aw ? warn : base);
          canvas.drawLine(mid, b, bw ? warn : base);
        }
      }
    }
    canvas.restore();

    // Latest point.
    if (segments.isNotEmpty) {
      final last = segments.last.last;
      _dot(canvas, plot, last, 4);
    }

    // Touch crosshair and tooltip.
    final sel = selected;
    if (sel != null && selectedText != null && selectedTime != null) {
      final x = plot.x(sel.time);
      final y = plot.y(sel.value);
      canvas.drawLine(
        Offset(x, r.top),
        Offset(x, r.bottom),
        Paint()
          ..color = Ft.mutedLight
          ..strokeWidth = 1,
      );
      _dot(canvas, plot, sel, 5.5);
      _tooltip(canvas, size, Offset(x, y));
    }
  }

  void _dot(Canvas canvas, _Plot plot, SeriesPoint p, double radius) {
    final c = Offset(plot.x(p.time), plot.y(p.value));
    final tone = _warm(p.value) ? Ft.warn : color;
    canvas.drawCircle(c, radius, Paint()..color = Colors.white);
    canvas.drawCircle(
      c,
      radius,
      Paint()
        ..color = tone
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
  }

  void _tooltip(Canvas canvas, Size size, Offset at) {
    final value = _text(
      selectedText!,
      const TextStyle(
        fontFamily: Ft.fontFamily,
        fontSize: 13,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      ),
    );
    final time = _text(
      selectedTime!,
      const TextStyle(
        fontFamily: Ft.fontFamily,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: Ft.mutedLight,
      ),
    );
    final w = math.max(value.width, time.width) + 20;
    final h = value.height + time.height + 14;
    final left = (at.dx - w / 2)
        .clamp(0.0, math.max(0.0, size.width - w))
        .toDouble();
    var top = at.dy - h - 12;
    if (top < 0) top = at.dy + 12;
    final box = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, w, h),
      const Radius.circular(8),
    );
    canvas.drawRRect(box, Paint()..color = Ft.ink);
    value.paint(canvas, Offset(left + 10, top + 7));
    time.paint(canvas, Offset(left + 10, top + 7 + value.height));
  }

  @override
  bool shouldRepaint(_ClimatePainter old) => true;
}
