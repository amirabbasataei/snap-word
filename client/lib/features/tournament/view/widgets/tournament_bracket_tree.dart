import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/dashed_tile.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_copy.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// Where everything sits in the bracket of [players] (a power of two, 4 … 256):
/// a column for the draw, one for the winners of each round and the champion
/// last. The numbers are the canvas' (`ZKnockout`, 16 players): a row is [row]
/// dp, column k sits [right] from the start edge.
class TournamentBracketLayout {
  final int players;

  const TournamentBracketLayout(this.players);

  static const headHeight = 22.0;
  static const headGap = 4.0;

  /// Room above the first row for the current round's band.
  static const topPad = 4.0;

  /// Room at each side: the champion's disc and its edge reach past [width].
  static const sidePad = 8.0;

  static const row = 27.0;
  static const nameEnd = 84.0;

  int get rounds => players.bitLength - 1;

  double size(int k) => k == rounds ? 40 : 24;
  double right(int k) => k == 0 ? 0 : 118 + 60.0 * (k - 1);
  double get width => right(rounds) + 36;

  /// The height of the rows.
  double get height => players * row;

  /// The vertical centre of slot [i] of column [k].
  double y(int k, int i) => (i + .5) * row * (1 << k);

  /// The centre of column [k], from the start edge (column 0 counts the names).
  double center(int k) => k == 0 ? nameEnd / 2 : right(k) + size(k) / 2;
}

/// The player's place in the bracket: the furthest column they reached. A
/// spectator of a finished night is shown the champion; otherwise null (the
/// top of the draw).
({int column, int slot})? tournamentBracketFocus(TournamentBracket b) {
  final rounds = b.rounds.length;
  for (var k = rounds; k >= 0; k--) {
    final i = b.myIndexIn(k);
    if (i >= 0) return (column: k, slot: i);
  }
  return b.finished ? (column: rounds, slot: 0) : null;
}

/// The bracket as a page one can move around like a document: it pans both
/// ways and zooms, the round names stay at the top, and it opens on the
/// player's own place. A small draw that nearly fits is just shrunk to fit.
class TournamentBracketViewport extends StatefulWidget {
  final TournamentBracket bracket;

  const TournamentBracketViewport({super.key, required this.bracket});

  /// Below this scale a wide bracket is not shrunk to fit: it pans instead.
  static const _minFit = 0.75;

  @override
  State<TournamentBracketViewport> createState() =>
      _TournamentBracketViewportState();
}

class _TournamentBracketViewportState extends State<TournamentBracketViewport> {
  final _controller = TransformationController();
  bool _placed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Matrix4 _opening(
    TournamentBracketLayout layout,
    Size view,
    Size content,
    double left,
    double scale,
    bool rtl,
  ) {
    final focus = tournamentBracketFocus(widget.bracket);
    double dx = rtl ? view.width - content.width * scale : 0;
    double dy = 0;
    if (focus != null) {
      final along = layout.center(focus.column);
      final x = left + (rtl ? layout.width - along : along);
      final y =
          TournamentBracketLayout.topPad + layout.y(focus.column, focus.slot);
      // Sideways, move only when the player's column would be out of sight
      // from the start edge (the names stay readable otherwise).
      final onScreen = dx + x * scale;
      const margin = 40.0;
      if (onScreen < margin || onScreen > view.width - margin) {
        dx = (view.width / 2 - x * scale).clamp(
          math.min(0, view.width - content.width * scale),
          0,
        );
      }
      dy = (view.height / 2 - y * scale).clamp(
        math.min(0, view.height - content.height * scale),
        0,
      );
    }
    return Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, scale, 1);
  }

  @override
  Widget build(BuildContext context) {
    final layout = TournamentBracketLayout(widget.bracket.players.length);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    const band =
        TournamentBracketLayout.headHeight + TournamentBracketLayout.headGap;
    return LayoutBuilder(
      builder: (context, c) {
        final padded = layout.width + 2 * TournamentBracketLayout.sidePad;
        final fit = c.maxWidth / padded;
        final scale =
            fit < 1 && fit >= TournamentBracketViewport._minFit ? fit : 1.0;
        final natural = layout.height + TournamentBracketLayout.topPad;
        final content = Size(math.max(padded, c.maxWidth), natural);
        final viewHeight =
            c.maxHeight.isFinite
                ? math.max(0.0, math.min(c.maxHeight - band, natural * scale))
                : natural * scale;
        final view = Size(c.maxWidth, viewHeight);
        final left = (content.width - layout.width) / 2;
        if (!_placed && view.width > 0 && view.height > 0) {
          _placed = true;
          _controller.value = _opening(layout, view, content, left, scale, rtl);
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: view.width,
              height: TournamentBracketLayout.headHeight,
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    final m = _controller.value;
                    final s = m.getMaxScaleOnAxis();
                    // The names follow sideways and stay at the top.
                    return Transform(
                      transform:
                          Matrix4.identity()
                            ..translateByDouble(m.getTranslation().x, 0, 0, 1)
                            ..scaleByDouble(s, s, 1, 1),
                      child: child,
                    );
                  },
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: content.width,
                    maxWidth: content.width,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: left,
                          top: 0,
                          width: layout.width,
                          height: TournamentBracketLayout.headHeight,
                          child: _Heads(
                            bracket: widget.bracket,
                            layout: layout,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: TournamentBracketLayout.headGap),
            SizedBox(
              width: view.width,
              height: view.height,
              child: InteractiveViewer(
                key: const ValueKey('tournament-bracket-viewer'),
                transformationController: _controller,
                constrained: false,
                // The viewer itself stops at «the whole bracket is in view».
                minScale: 0.05,
                maxScale: 2,
                child: SizedBox(
                  width: content.width,
                  height: content.height,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: left,
                        top: TournamentBracketLayout.topPad,
                        width: layout.width,
                        height: layout.height,
                        child: RepaintBoundary(
                          child: TournamentBracketTree(bracket: widget.bracket),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The round names over the columns; the current one is filled.
class _Heads extends StatelessWidget {
  final TournamentBracket bracket;
  final TournamentBracketLayout layout;

  const _Heads({required this.bracket, required this.layout});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final stage = bracket.stage;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (var k = 0; k <= layout.rounds; k++)
          () {
            final champion = k == layout.rounds;
            final w =
                k == 0
                    ? TournamentBracketLayout.nameEnd
                    : (champion ? 52.0 : 62.0);
            final cur = k == stage;
            final done = k < stage;
            final fill = champion ? z.amber : z.indigo;
            final on = champion ? z.onAmber : z.onIndigo;
            final color = cur ? on : z.ink60;
            return PositionedDirectional(
              // The last name must not stick out of the page.
              start: math.min(
                layout.center(k) - w / 2,
                layout.width + TournamentBracketLayout.sidePad - w,
              ),
              top: 0,
              width: w,
              height: TournamentBracketLayout.headHeight,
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
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (done) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: TournamentIcons.check(
                            color,
                            size: 11,
                            width: 4,
                          ),
                        ),
                        const SizedBox(width: 3),
                      ],
                      Text(
                        champion
                            ? 'قهرمان'
                            : tournamentRoundShort(layout.players >> k),
                        maxLines: 1,
                        style: tournamentText(
                          10.5,
                          FontWeight.w900,
                          color,
                          height: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }(),
      ],
    );
  }
}

/// The rows of the bracket, joined by connectors: one fixed-size drawing of
/// `layout.width × layout.height`.
class TournamentBracketTree extends StatelessWidget {
  final TournamentBracket bracket;

  const TournamentBracketTree({super.key, required this.bracket});

  /// Above this many players only the player's own live match blinks: every
  /// blinking dot is an animation of its own.
  static const _blinkAllUpTo = 32;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final layout = TournamentBracketLayout(bracket.players.length);
    final rounds = layout.rounds;
    final stage = bracket.stage;
    final live = bracket.live;
    final cols = [for (var k = 0; k <= rounds; k++) bracket.column(k)];
    final byId = {for (final p in bracket.players) p.id: p};
    final me = bracket.myId;
    final focus = tournamentBracketFocus(bracket);
    final mine = focus != null && byId.containsKey(me) ? focus : null;

    // A player moved on when the next column holds them in their match slot.
    bool advanced(int k, int i) =>
        k < rounds &&
        cols[k + 1][i >> 1] != null &&
        cols[k + 1][i >> 1] == cols[k][i];
    bool lost(int k, int i) =>
        k < rounds &&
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
    if (stage < rounds) {
      final w =
          stage == 0
              ? TournamentBracketLayout.nameEnd + 12
              : layout.size(stage) + 12;
      bands.add(
        PositionedDirectional(
          start: layout.right(stage) - 6,
          width: w,
          top: -4,
          height: layout.height,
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
          start: layout.right(rounds) - 8,
          width: layout.size(rounds) + 16,
          top: layout.height / 2 - 36,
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

    // «This is you»: behind the player's furthest place.
    if (mine != null) {
      final k = mine.column;
      final h = k == 0 ? 26.0 : layout.size(k) + (k == rounds ? 8 : 14);
      bands.add(
        PositionedDirectional(
          key: const ValueKey('tournament-my-position'),
          start: k == 0 ? -4 : layout.right(k) - (h - layout.size(k)) / 2,
          width: k == 0 ? TournamentBracketLayout.nameEnd + 8 : h,
          top: layout.y(k, mine.slot) - h / 2,
          height: h,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: z.coral.withValues(alpha: .24),
              border: Border.all(color: z.coral, width: 2),
              borderRadius: BorderRadius.circular(999),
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
    for (var k = 0; k < rounds; k++) {
      final start =
          k == 0
              ? TournamentBracketLayout.nameEnd
              : layout.right(k) + layout.size(k);
      final next = layout.right(k + 1);
      final join = (start + next) / 2;
      final n = cols[k].length ~/ 2;
      for (var j = 0; j < n; j++) {
        final ya = layout.y(k, 2 * j);
        final yb = layout.y(k, 2 * j + 1);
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
          next,
          join - next,
          ym - 1.5,
          3,
          decided ? lineColor(cols[k + 1][j]) : zs.track,
        );
        if (k == stage && !decided) {
          final blinks =
              live &&
              (layout.players <= _blinkAllUpTo ||
                  (mine != null && mine.column == k && mine.slot >> 1 == j));
          final dot = _roundDot(live ? z.coral : z.surface, zs.outline);
          dots.add(
            PositionedDirectional(
              start: join - 7,
              top: ym - 7,
              width: 14,
              height: 14,
              child: blinks ? TournamentBlink(child: dot) : dot,
            ),
          );
        }
      }
    }

    // Discs, names, crowns.
    for (var k = 0; k <= rounds; k++) {
      final champion = k == rounds;
      for (var i = 0; i < cols[k].length; i++) {
        final id = cols[k][i];
        final s = layout.size(k);
        final y = layout.y(k, i);
        if (id == null) {
          discs.add(
            PositionedDirectional(
              start: layout.right(k),
              top: y - s / 2,
              width: s,
              height: s,
              child: _Unknown(size: s),
            ),
          );
          continue;
        }
        final p = byId[id]!;
        final dead = lost(k, i);
        final isMe = id == me;
        discs.add(
          PositionedDirectional(
            start: layout.right(k),
            top: y - s / 2,
            width: s,
            height: s,
            child: TournamentDisc(
              size: s,
              tint: p.tint,
              text: p.initial,
              fontSize: champion ? 19 : 12,
              border: champion ? 3 : 2.5,
              dead: dead,
              ring: isMe && !champion ? z.coral : null,
              shadows:
                  champion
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
        if (champion) {
          crowns.add(
            PositionedDirectional(
              start: layout.right(k) + 6,
              top: y - 20 - 30,
              child: Transform.rotate(
                angle: -8 * math.pi / 180,
                child: TournamentIcons.crown(z.amber, zs.outline),
              ),
            ),
          );
        }
        if (k == 0) {
          names.add(
            PositionedDirectional(
              start: s + 6,
              width: TournamentBracketLayout.nameEnd - s - 6,
              top: y - 9,
              height: 18,
              child: Opacity(
                opacity: dead ? .4 : 1,
                child: Text(
                  isMe ? 'تو' : p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tournamentText(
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

    return Stack(
      clipBehavior: Clip.none,
      children: [...bands, ...lines, ...dots, ...names, ...discs, ...crowns],
    );
  }

  static Widget _roundDot(Color fill, Color outline) => DecoratedBox(
    decoration: BoxDecoration(
      color: fill,
      shape: BoxShape.circle,
      border: Border.all(color: outline, width: 2.5),
    ),
  );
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
          style: tournamentText(
            12,
            FontWeight.w900,
            context.z.ink60,
            height: 1,
          ),
        ),
      ),
    );
  }
}
