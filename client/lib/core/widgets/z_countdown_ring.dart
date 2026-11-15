import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';

/// The countdown ring of ZOppDeciding and ZWaitOpp (canvas SVG, viewBox 124):
/// a wash disc in a 16 outline, a 9 track and a round-capped arc that drains
/// clockwise from the top. Drawn on a 124 grid and scaled to [size], so the
/// strokes scale with it.
///
/// The arc slides to each new [progress] over a second (the owners tick once
/// a second) and fades to a new [arc] colour in 300 ms. [child] is centred.
class ZCountdownRing extends StatelessWidget {
  final double size;

  /// 0..1 — the part of the ring still drawn.
  final double progress;
  final Color arc;
  final Widget? child;

  const ZCountdownRing({
    super.key,
    required this.size,
    required this.progress,
    required this.arc,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: progress),
            duration: const Duration(seconds: 1),
            builder:
                (context, value, _) => TweenAnimationBuilder<Color?>(
                  tween: ColorTween(end: arc),
                  duration: const Duration(milliseconds: 300),
                  builder:
                      (context, color, _) => CustomPaint(
                        size: Size.square(size),
                        painter: _RingPainter(
                          progress: value,
                          fill: z.wash,
                          outline: zs.outline,
                          track: zs.track,
                          arc: color ?? arc,
                        ),
                      ),
                ),
          ),
          if (child != null) child!,
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color fill;
  final Color outline;
  final Color track;
  final Color arc;

  const _RingPainter({
    required this.progress,
    required this.fill,
    required this.outline,
    required this.track,
    required this.arc,
  });

  static const _grid = 124.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / _grid);
    const c = Offset(_grid / 2, _grid / 2);
    const r = 50.0;
    canvas.drawCircle(c, r, Paint()..color = fill);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16,
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = arc
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.fill != fill ||
      old.outline != outline ||
      old.track != track ||
      old.arc != arc;
}
