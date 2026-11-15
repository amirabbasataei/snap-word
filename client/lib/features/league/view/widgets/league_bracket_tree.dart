import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/dashed_tile.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/view/widgets/league_icons.dart';
import 'package:wordchain/features/league/view/widgets/league_parts.dart';

/// The 16-player tree of the canvas (`ZKnockout`): five columns — the draw,
/// then the winners of each round, ending in the champion — joined by
/// connectors. It is one fixed-size drawing (334 × 454 dp) laid out on the
/// canvas' own coordinates and scaled down on a narrower phone.
class LeagueBracketTree extends StatelessWidget {
  final LeagueBracket bracket;

  const LeagueBracketTree({super.key, required this.bracket});

  static const width = 334.0;
  static const headHeight = 22.0;
  static const headGap = 8.0;
  static const bodyHeight = 432.0;
  static const height = headHeight + headGap + bodyHeight;

  // Canvas geometry: a row is [_row] dp; column k sits [_right] from the
  // start edge and its discs are [_size] wide.
  static const _row = 27.0;
  static const _size = [24.0, 24.0, 24.0, 24.0, 40.0];
  static const _right = [0.0, 118.0, 178.0, 238.0, 298.0];
  static const _nameEnd = 84.0;

  static const _heads = [
    'یک‌هشتم',
    'یک‌چهارم',
    'نیمه‌نهایی',
    'فینال',
    'قهرمان',
  ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final scale =
            c.maxWidth.isFinite && c.maxWidth < width
                ? c.maxWidth / width
                : 1.0;
        final tree = SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              ..._heads_(context),
              PositionedDirectional(
                start: 0,
                top: headHeight + headGap,
                width: width,
                height: bodyHeight,
                child: Stack(clipBehavior: Clip.none, children: _body(context)),
              ),
            ],
          ),
        );
        if (scale == 1) return Center(child: tree);
        return SizedBox(
          height: height * scale,
          child: FittedBox(fit: BoxFit.fitWidth, child: tree),
        );
      },
    );
  }

  double _y(int k, int i) => (i + .5) * _row * (1 << k);

  List<Widget> _heads_(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final stage = bracket.stage;
    return [
      for (var k = 0; k < 5; k++)
        () {
          final cx = k == 0 ? 42.0 : _right[k] + _size[k] / 2;
          final w = k == 0 ? 84.0 : 62.0;
          final cur = k == stage;
          final done = k < stage;
          final fill = k == 4 ? z.amber : z.indigo;
          final on = k == 4 ? z.onAmber : z.onIndigo;
          final color = cur ? on : z.ink60;
          return PositionedDirectional(
            start: cx - w / 2,
            top: 0,
            width: w,
            height: headHeight,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cur ? fill : null,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: cur ? zs.outline : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (done) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: LeagueIcons.check(color, size: 11, width: 4),
                    ),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    _heads[k],
                    maxLines: 1,
                    style: leagueText(10.5, FontWeight.w900, color, height: 1),
                  ),
                ],
              ),
            ),
          );
        }(),
    ];
  }

  List<Widget> _body(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final stage = bracket.stage;
    final live = bracket.live;
    final cols = [for (var k = 0; k <= 4; k++) bracket.column(k)];
    final me = bracket.myId;

    // A player moved on when the next column holds them in their match slot.
    bool advanced(int k, int i) =>
        k < 4 &&
        cols[k + 1][i >> 1] != null &&
        cols[k + 1][i >> 1] == cols[k][i];
    bool lost(int k, int i) =>
        k < 4 &&
        cols[k + 1][i >> 1] != null &&
        cols[k + 1][i >> 1] != cols[k][i];

    Color lineColor(String? id) => id == me ? z.coral : zs.outline;

    final bands = <Widget>[];
    final lines = <Widget>[];
    final dots = <Widget>[];
    final names = <Widget>[];
    final discs = <Widget>[];
    final crowns = <Widget>[];

    // Current-round band.
    if (stage <= 3) {
      final w = stage == 0 ? _nameEnd + 12 : _size[stage] + 12;
      bands.add(
        PositionedDirectional(
          start: _right[stage] - 6,
          width: w,
          top: -4,
          height: bodyHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: z.wash,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
      );
    } else {
      bands.add(
        PositionedDirectional(
          start: _right[4] - 8,
          width: _size[4] + 16,
          top: bodyHeight / 2 - 36,
          height: 72,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: z.wash,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
      );
    }

    void seg(double r, double w, double top, double h, Color color) {
      lines.add(
        PositionedDirectional(
          start: r,
          width: w,
          top: top,
          height: h,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      );
    }

    // Connectors from column k to k + 1.
    for (var k = 0; k < 4; k++) {
      final start = k == 0 ? _nameEnd : _right[k] + _size[k];
      final join = (start + _right[k + 1]) / 2;
      final n = cols[k].length ~/ 2;
      for (var j = 0; j < n; j++) {
        final ya = _y(k, 2 * j);
        final yb = _y(k, 2 * j + 1);
        final ym = (ya + yb) / 2;
        final decided = cols[k + 1][j] != null;
        final upperWon = decided && advanced(k, 2 * j);
        final lowerWon = decided && !upperWon;
        final cA = upperWon ? lineColor(cols[k][2 * j]) : zs.track;
        final cB = lowerWon ? lineColor(cols[k][2 * j + 1]) : zs.track;
        seg(start, join - start + 1.5, ya - 1.5, 3, cA);
        seg(start, join - start + 1.5, yb - 1.5, 3, cB);
        seg(join - 1.5, 3, ya - 1.5, ym - ya + 1.5, cA);
        seg(join - 1.5, 3, ym, yb - ym + 1.5, cB);
        seg(
          _right[k + 1],
          join - _right[k + 1],
          ym - 1.5,
          3,
          decided ? lineColor(cols[k + 1][j]) : zs.track,
        );
        if (k == stage && !decided) {
          dots.add(
            PositionedDirectional(
              start: join - 7,
              top: ym - 7,
              width: 14,
              height: 14,
              child:
                  live
                      ? _LiveRoundDot(fill: z.coral, outline: zs.outline)
                      : _roundDot(z.surface, zs.outline),
            ),
          );
        }
      }
    }

    // Discs, names, crowns.
    for (var k = 0; k < 5; k++) {
      for (var i = 0; i < cols[k].length; i++) {
        final id = cols[k][i];
        final s = _size[k];
        final y = _y(k, i);
        if (id == null) {
          discs.add(
            PositionedDirectional(
              start: _right[k],
              top: y - s / 2,
              width: s,
              height: s,
              child: _Unknown(size: s),
            ),
          );
          continue;
        }
        final p = bracket.player(id);
        final dead = lost(k, i);
        final isMe = id == me;
        discs.add(
          PositionedDirectional(
            start: _right[k],
            top: y - s / 2,
            width: s,
            height: s,
            child: LeagueDisc(
              size: s,
              tint: p.tint,
              text: p.initial,
              fontSize: k == 4 ? 19 : 12,
              border: k == 4 ? 3 : 2.5,
              dead: dead,
              ring: isMe && k != 4 ? z.coral : null,
              shadows:
                  k == 4
                      ? [
                        BoxShadow(
                          color: zs.outline,
                          offset: const Offset(0, 3),
                          spreadRadius: 3,
                        ),
                        BoxShadow(
                          color: z.amberDeep,
                          offset: const Offset(0, 3),
                        ),
                      ]
                      : const [],
            ),
          ),
        );
        if (k == 4) {
          crowns.add(
            PositionedDirectional(
              start: _right[4] + 6,
              top: y - 20 - 30,
              child: Transform.rotate(
                angle: -8 * 3.141592653589793 / 180,
                child: LeagueIcons.crown(z.amber, zs.outline),
              ),
            ),
          );
        }
        if (k == 0) {
          names.add(
            PositionedDirectional(
              start: _size[0] + 6,
              width: _nameEnd - _size[0] - 6,
              top: y - 9,
              height: 18,
              child: Opacity(
                opacity: dead ? .4 : 1,
                child: Text(
                  isMe ? 'تو' : p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: leagueText(
                    isMe ? 12.5 : 11,
                    isMe ? FontWeight.w900 : FontWeight.w800,
                    isMe ? zs.coralInk : z.ink,
                    height: 18 / (isMe ? 12.5 : 11),
                  ),
                ),
              ),
            ),
          );
        }
      }
    }

    return [...bands, ...lines, ...dots, ...names, ...discs, ...crowns];
  }

  static Widget _roundDot(Color fill, Color outline) => DecoratedBox(
    decoration: BoxDecoration(
      color: fill,
      shape: BoxShape.circle,
      border: Border.all(color: outline, width: 2.5),
    ),
  );
}

/// A match still being played: the round's join dot, blinking coral.
class _LiveRoundDot extends StatelessWidget {
  final Color fill;
  final Color outline;

  const _LiveRoundDot({required this.fill, required this.outline});

  @override
  Widget build(BuildContext context) =>
      LeagueBlink(child: LeagueBracketTree._roundDot(fill, outline));
}

/// A not-yet-known player: dashed ring and «؟».
class _Unknown extends StatelessWidget {
  final double size;

  const _Unknown({required this.size});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: DashedBorderPainter(
        radius: size / 2,
        color: context.zs.chain,
        strokeWidth: 2.5,
        dashWidth: 5,
        dashGap: 2.5,
        inset: 1.25,
        cssPhase: true,
      ),
      child: Center(
        child: Text(
          '؟',
          style: leagueText(12, FontWeight.w900, context.z.ink60, height: 1),
        ),
      ),
    );
  }
}
