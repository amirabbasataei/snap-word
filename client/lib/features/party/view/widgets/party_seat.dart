import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/avatar_initial.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/dashed_tile.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/core/widgets/z_countdown_ring.dart';
import 'package:wordchain/core/widgets/z_disc_avatar.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_table_layout.dart';

/// Lays a disc and a name card out as [spot] says, inside the seat's box.
class _SeatBox extends StatelessWidget {
  final PartySeatSpot spot;
  final PartySeatMetrics metrics;
  final Widget disc;
  final Widget card;

  /// Drawn on top, in the box's coordinates.
  final List<Widget> over;

  const _SeatBox({
    required this.spot,
    required this.metrics,
    required this.disc,
    required this.card,
    this.over = const [],
  });

  @override
  Widget build(BuildContext context) {
    final m = metrics;
    final at = spot.disc - spot.rect.topLeft;
    final discLeft = at.dx - m.ring / 2;
    final discTop = at.dy - m.ring / 2;

    final Widget plate = switch (spot.shape) {
      PartySeatShape.cardBelow => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: m.cardHeight,
        child: Center(child: card),
      ),
      PartySeatShape.cardAbove => Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: m.cardHeight,
        child: Center(child: card),
      ),
      PartySeatShape.cardBeside => Positioned(
        left: spot.cardSide < 0 ? 0 : null,
        right: spot.cardSide > 0 ? 0 : null,
        top: at.dy - m.cardHeight / 2,
        width: m.sideCardWidth,
        height: m.cardHeight,
        // Against the disc, whatever the name's length.
        child: Align(
          alignment:
              spot.cardSide < 0 ? Alignment.centerRight : Alignment.centerLeft,
          child: card,
        ),
      ),
    };

    return Stack(
      clipBehavior: Clip.none,
      children: [
        plate,
        Positioned(
          left: discLeft,
          top: discTop,
          width: m.ring,
          height: m.ring,
          child: disc,
        ),
        ...over,
      ],
    );
  }
}

/// One player at the table: the disc (inside the countdown ring on their
/// turn) and a card with the name and, in a race, their number. A player who
/// is out is greyed with a ✕.
class PartySeat extends StatelessWidget {
  final PartyPlayer player;

  /// Position in the turn order; picks the disc colour.
  final int order;
  final PartySeatSpot spot;
  final PartySeatMetrics metrics;
  final bool isMe;

  /// Null in the waiting room.
  final PartyMode? mode;
  final bool current;

  /// Current seat only: the turn clock.
  final int secondsLeft;
  final int turnSeconds;
  final bool host;
  final bool skipped;
  final bool selectable;
  final VoidCallback? onTap;

  /// Waiting room, host only: a bot that a tap takes out.
  final VoidCallback? onRemove;

  /// Race: the change just applied to the number.
  final int? delta;

  const PartySeat({
    super.key,
    required this.player,
    required this.order,
    required this.spot,
    required this.metrics,
    this.isMe = false,
    this.mode,
    this.current = false,
    this.secondsLeft = 0,
    this.turnSeconds = 1,
    this.host = false,
    this.skipped = false,
    this.selectable = false,
    this.onTap,
    this.onRemove,
    this.delta,
  });

  String _spoken() {
    final parts = [
      isMe ? PartyCopy.you : player.name,
      if (host) PartyCopy.host,
      if (mode == PartyMode.race && !player.out) PartyCopy.left(player.count),
      if (mode != null && player.out) PartyCopy.outPill,
      if (current) 'نوبتشه',
      if (skipped) PartyCopy.skippedChip,
    ];
    return parts.join('، ');
  }

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap ?? onRemove;
    final z = context.z;
    final zs = context.zs;
    final reduced = homeReducedMotion(context);
    final m = metrics;
    final out = player.out;

    final (discFill, onDisc) =
        out
            ? (z.wash, z.ink60)
            : player.bot
            ? (z.amber, z.onAmber)
            : isMe
            ? (z.indigo, z.onIndigo)
            : switch (order % 3) {
              1 => (z.coral, zs.onCoralSm),
              2 => (z.teal, z.onTeal),
              _ => (z.amber, z.onAmber),
            };
    // The countdown ring takes the disc's edge, so the disc shrinks into it.
    final discSize = current ? m.ring * .66 : m.disc;

    final disc = Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        if (current)
          ZCountdownRing(
            size: m.ring,
            progress:
                turnSeconds <= 0
                    ? 0
                    : (secondsLeft / turnSeconds).clamp(0.0, 1.0),
            arc:
                secondsLeft <= GameConstants.tickFromSeconds
                    ? z.coral
                    : z.teal,
          ),
        if (selectable) _PulseHalo(size: m.ring),
        ZDiscAvatar(
          fill: discFill,
          onFill: onDisc,
          // No letter draws the robot.
          letter:
              player.bot ? null : avatarInitial(player.name, fallback: '؟'),
          size: discSize,
          avatarId: player.avatarId,
        ),
      ],
    );

    final onAmber = current && !out;
    final ink = onAmber ? z.onAmber : z.ink;
    final count =
        mode == PartyMode.race && !out
            ? TweenAnimationBuilder<int>(
              tween: IntTween(end: math.max(0, player.count)),
              duration:
                  reduced ? Duration.zero : const Duration(milliseconds: 500),
              builder:
                  (context, value, _) => Text(
                    toPersianDigits(value),
                    style: partyText(
                      m.countSize,
                      FontWeight.w900,
                      ink,
                      height: 1.15,
                    ),
                  ),
            )
            : null;

    final beside = spot.shape == PartySeatShape.cardBeside;
    final maxWidth = beside ? m.sideCardWidth : m.cardWidth;
    final card = ChunkyBox(
      fill:
          out
              ? z.wash
              : current
              ? z.amber
              : isMe
              ? z.tintIndigo
              : z.surface,
      depth: current ? 4 : 2,
      radius: 11,
      borderWidth: ZGame.outlineInner,
      highlight: false,
      padding: const EdgeInsets.fromLTRB(6, 1, 6, 1),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: beside ? maxWidth - 17 : maxWidth * .66,
          maxWidth: maxWidth - 17,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth - 17),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isMe ? PartyCopy.you : player.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: partyText(m.nameSize, FontWeight.w800, ink),
                ),
                if (count != null) count,
              ],
            ),
          ),
        ),
      ),
    );

    final at = spot.disc - spot.rect.topLeft;
    final half = m.ring / 2;
    Widget seat = _SeatBox(
      spot: spot,
      metrics: m,
      disc: disc,
      card: card,
      over: [
        if (out)
          Positioned(
            left: at.dx - m.ring * .2,
            top: at.dy + m.disc / 2 - m.ring * .34,
            child: _Badge(
              size: m.ring * .4,
              fill: z.coral,
              child: PartyIcons.cross(zs.onCoralSm, size: m.ring * .2),
            ),
          ),
        if (onRemove != null)
          Positioned(
            left: at.dx + half - 18,
            // On the disc's corner away from the name card.
            top:
                spot.shape == PartySeatShape.cardAbove
                    ? at.dy + half - 20
                    : at.dy - half - 2,
            child: _Badge(
              size: 22,
              fill: z.coral,
              child: PartyIcons.cross(zs.onCoralSm, size: 11),
            ),
          ),
        if (selectable)
          Positioned(
            left: at.dx - half - 4,
            top: at.dy - half - 2,
            child: _Badge(
              size: 22,
              fill: z.teal,
              child: PartyIcons.rule(
                PartyRuleKind.choose,
                z.onTeal,
                size: 14,
              ),
            ),
          ),
        if (host)
          Positioned(
            left: at.dx - 12,
            // Clear of the card when it sits above the disc.
            top:
                spot.shape == PartySeatShape.cardAbove
                    ? -13
                    : at.dy - discSize / 2 - 13,
            child: PartyIcons.crown(z.amber, zs.outline, width: 24),
          ),
        if (delta != null)
          Positioned(
            left: at.dx + half - 16,
            top: at.dy - half - 4,
            child: _Tag(
              fill: delta! < 0 ? z.teal : z.coral,
              color: delta! < 0 ? z.onTeal : zs.onCoralSm,
              text: formatSignedPersianNumber(delta!),
              ltr: true,
            ),
          ),
        if (skipped)
          Positioned(
            left: at.dx - 24,
            width: 48,
            // On the disc's edge away from the card, so the face shows.
            top:
                spot.shape == PartySeatShape.cardBelow
                    ? at.dy - m.disc / 2 - 15
                    : at.dy + m.disc / 2 - 7,
            child: Center(
              child: _Tag(
                fill: z.coral,
                color: zs.onCoralSm,
                text: PartyCopy.skippedChip,
              ),
            ),
          ),
      ],
    );

    if (out) seat = Opacity(opacity: .62, child: seat);
    if (skipped && !reduced) seat = _Shake(child: seat);

    return Semantics(
      container: true,
      button: onTap != null,
      onTap: onTap,
      label: onRemove == null ? _spoken() : PartyCopy.removeBot(player.name),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: seat,
      ),
    );
  }
}

/// An empty place in the waiting room.
class PartyEmptySeat extends StatelessWidget {
  final PartySeatSpot spot;
  final PartySeatMetrics metrics;

  const PartyEmptySeat({super.key, required this.spot, required this.metrics});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final m = metrics;
    final dash = context.zs.outline.withValues(alpha: .55);
    return _SeatBox(
      spot: spot,
      metrics: m,
      disc: Center(
        child: CustomPaint(
          painter: DashedBorderPainter(
            radius: m.disc / 2,
            color: dash,
            strokeWidth: 2.5,
            dashWidth: 6,
            dashGap: 4,
          ),
          child: Container(
            width: m.disc,
            height: m.disc,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: z.surface.withValues(alpha: .7),
              shape: BoxShape.circle,
            ),
            child: PartyIcons.plus(z.ink60, size: m.disc * .4),
          ),
        ),
      ),
      card: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        decoration: BoxDecoration(
          color: z.surface.withValues(alpha: .85),
          borderRadius: BorderRadius.circular(999),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            PartyCopy.emptySeat,
            style: partyText(m.nameSize, FontWeight.w800, z.ink60),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final double size;
  final Color fill;
  final Widget child;

  const _Badge({required this.size, required this.fill, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: fill,
      shape: BoxShape.circle,
      border: Border.all(color: context.zs.outline, width: 2),
    ),
    child: child,
  );
}

class _Tag extends StatelessWidget {
  final Color fill;
  final Color color;
  final String text;
  final bool ltr;

  const _Tag({
    required this.fill,
    required this.color,
    required this.text,
    this.ltr = false,
  });

  @override
  Widget build(BuildContext context) => ChunkyBox(
    fill: fill,
    depth: 2,
    radius: 999,
    borderWidth: 2,
    highlight: false,
    padding: const EdgeInsets.symmetric(horizontal: 7),
    child: Text(
      text,
      textDirection: ltr ? TextDirection.ltr : null,
      style: partyText(12.5, FontWeight.w900, color, height: 1.45),
    ),
  );
}

/// The chooser's «tap me» ring; still under reduced motion.
class _PulseHalo extends StatelessWidget {
  final double size;

  const _PulseHalo({required this.size});

  @override
  Widget build(BuildContext context) {
    final teal = context.z.teal;
    Widget halo(double scale) => Transform.scale(
      scale: scale,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: teal, width: 4),
        ),
      ),
    );
    if (homeReducedMotion(context)) return halo(1);
    return HomeClock(
      enabled: true,
      builder:
          (context, ms, _) => halo(HomeLoop.swing(ms, 500, 1, 1.14)),
    );
  }
}

/// One short side-to-side shake on mount (the skipped seat).
class _Shake extends StatelessWidget {
  final Widget child;

  const _Shake({required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 450),
    builder:
        (context, t, child) => Transform.translate(
          offset: Offset(math.sin(t * math.pi * 6) * 5 * (1 - t), 0),
          child: child,
        ),
    child: child,
  );
}
