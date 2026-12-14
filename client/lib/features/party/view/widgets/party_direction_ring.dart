import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:wordchain/features/party/view/widgets/party_table_layout.dart';

/// The dashed circle (ellipse on short screens) the seats sit on.
class PartyRingPainter extends CustomPainter {
  final PartyTableLayout layout;
  final Color color;

  const PartyRingPainter({required this.layout, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final path =
        Path()..addOval(
          Rect.fromCenter(
            center: layout.tableCentre,
            width: layout.rx * 2,
            height: layout.ry * 2,
          ),
        );
    final dashes = Path();
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 14) {
        dashes.addPath(
          metric.extractPath(d, math.min(d + 7, metric.length)),
          Offset.zero,
        );
      }
    }
    canvas.drawPath(
      dashes,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(PartyRingPainter old) =>
      old.layout != layout || old.color != color;
}

/// Where the arrowheads rest: on the arc between each pair of neighbours,
/// half way along the part no seat covers. Null where two seats leave no gap.
List<double?> partyArrowAngles(PartyTableLayout layout) {
  final count = layout.seats.length;
  final step = 2 * math.pi / count;
  final hidden = [for (final s in layout.seats) s.rect.inflate(6)];
  bool showing(double angle) {
    final p = layout.pointAt(angle);
    return !hidden.any((r) => r.contains(p));
  }

  return [
    for (var i = 0; i < count; i++)
      () {
        const samples = 120;
        final middle = step * (i + .5);
        var bestStart = 0;
        var best = 0;
        var run = 0;
        for (var k = 0; k <= samples; k++) {
          run = showing(step * (i + k / samples)) ? run + 1 : 0;
          if (run > best) {
            best = run;
            bestStart = k - run + 1;
          }
        }
        if (best == 0) return null;
        final from = step * (i + bestStart / samples);
        final to = step * (i + (bestStart + best - 1) / samples);
        if ((layout.pointAt(from) - layout.pointAt(to)).distance < 6) {
          return null;
        }
        // The true middle when there is air around it, so the arrows stay
        // evenly spaced.
        if (middle - from > step * .08 && to - middle > step * .08) {
          return middle;
        }
        return (from + to) / 2;
      }(),
  ];
}

/// The arrowheads on the ring, pointing the way the turns go. [progress] below
/// 1 is the reverse: they run once round the table the new way, turning as
/// they set off.
class PartyArrowsPainter extends CustomPainter {
  final PartyTableLayout layout;
  final List<double?> angles;
  final bool clockwise;
  final double progress;
  final Color fill;
  final Color outline;

  const PartyArrowsPainter({
    required this.layout,
    required this.angles,
    required this.clockwise,
    required this.progress,
    required this.fill,
    required this.outline,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final way = clockwise ? 1.0 : -1.0;
    final moving = progress < 1;
    final swept = way * 2 * math.pi * progress;
    final turn = math.pi * (1 - (progress / .25).clamp(0.0, 1.0));

    void arrow(double angle, double alpha) {
      final at = layout.pointAt(angle);
      // The tangent in the direction of play.
      final heading =
          math.atan2(
            -layout.ry * math.sin(angle) * way,
            -layout.rx * math.cos(angle) * way,
          ) +
          (moving ? turn : 0);
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(heading);
      final head =
          Path()
            ..moveTo(9, 0)
            ..lineTo(-6, -8)
            ..lineTo(-2, 0)
            ..lineTo(-6, 8)
            ..close();
      canvas.drawPath(
        head,
        Paint()
          ..color = outline.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(head, Paint()..color = fill.withValues(alpha: alpha));
      canvas.restore();
    }

    for (final rest in angles) {
      if (rest == null) continue;
      if (moving) {
        // A short trail, so the spin reads even in one frame.
        for (var ghost = 3; ghost >= 1; ghost--) {
          arrow(rest + swept - way * ghost * .14, .55 - ghost * .13);
        }
      }
      arrow(rest + swept, 1);
    }
  }

  @override
  bool shouldRepaint(PartyArrowsPainter old) =>
      old.layout != layout ||
      old.clockwise != clockwise ||
      old.progress != progress ||
      old.fill != fill ||
      old.outline != outline;
}
