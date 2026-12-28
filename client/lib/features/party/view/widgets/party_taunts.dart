import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_table_layout.dart';

/// What the players just said, each beside their own name on the table, gone
/// after [visibleFor]. Lies over the table and takes no touches.
class PartyTauntLayer extends StatefulWidget {
  final PartyTableLayout layout;

  /// In seat order, the local player first.
  final List<PartyPlayer> players;

  /// The last taunt or message of each player.
  final Map<String, PartyTaunt> taunts;

  const PartyTauntLayer({
    super.key,
    required this.layout,
    required this.players,
    required this.taunts,
  });

  static const visibleFor = Duration(seconds: 4);

  @override
  State<PartyTauntLayer> createState() => _PartyTauntLayerState();
}

class _PartyTauntLayerState extends State<PartyTauntLayer> {
  /// The taunts on screen, by player.
  final _timers = <String, Timer>{};

  /// Where each of them went. Kept while the table stays the same, so a bubble
  /// does not jump when a neighbour's goes away.
  final _placed = <String, Rect>{};

  @override
  void initState() {
    super.initState();
    widget.taunts.keys.forEach(_show);
  }

  @override
  void didUpdateWidget(PartyTauntLayer old) {
    super.didUpdateWidget(old);
    if (old.layout.size != widget.layout.size ||
        old.players.length != widget.players.length) {
      _placed.clear();
    }
    for (final MapEntry(key: id, value: taunt) in widget.taunts.entries) {
      if (old.taunts[id]?.seq != taunt.seq) _show(id);
    }
  }

  void _show(String id) {
    _timers[id]?.cancel();
    _placed.remove(id);
    _timers[id] = Timer(PartyTauntLayer.visibleFor, () {
      if (!mounted) return;
      setState(() {
        _timers.remove(id);
        _placed.remove(id);
      });
    });
  }

  @override
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final players = widget.players;
    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < players.length; i++)
            if (widget.taunts[players[i].id] case final taunt?
                when _timers.containsKey(players[i].id))
              _bubble(context, i, players[i], taunt),
        ],
      ),
    );
  }

  Widget _bubble(BuildContext context, int i, PartyPlayer p, PartyTaunt taunt) {
    final style = _Bubble.textStyle(context);
    final rect =
        _placed[p.id] ??= partyTauntRect(
          widget.layout,
          i,
          taken: _placed.values,
          measure: (maxWidth) {
            final painter = TextPainter(
              text: TextSpan(text: taunt.text, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: _Bubble.maxLines,
            )..layout(maxWidth: maxWidth - _Bubble.frame.width);
            final size = painter.size;
            painter.dispose();
            // A pixel to spare, so rounding never breaks a line the measure kept.
            return Size(
              size.width.ceilToDouble() + 1 + _Bubble.frame.width,
              size.height.ceilToDouble() + _Bubble.frame.height,
            );
          },
        );
    return Positioned.fromRect(
      key: ValueKey('taunt-${p.id}-${taunt.seq}'),
      rect: rect,
      child: Semantics(
        liveRegion: true,
        label: '${p.name}: ${taunt.text}',
        excludeSemantics: true,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: homeReducedMotion(context) ? 1 : .6, end: 1),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutBack,
          builder:
              (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
          child: _Bubble(text: taunt.text),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;

  const _Bubble({required this.text});

  static const maxLines = 5;
  static const _padding = EdgeInsets.symmetric(horizontal: 7, vertical: 2);

  /// What the bubble adds around its text: padding, outline, bottom edge.
  static final frame = Size(
    _padding.horizontal + 2 * ZGame.outlineInner,
    _padding.vertical + 2 * ZGame.outlineInner,
  );

  static TextStyle textStyle(BuildContext context) => DefaultTextStyle.of(
    context,
  ).style.merge(partyText(10.5, FontWeight.w700, context.z.ink, height: 1.4));

  @override
  Widget build(BuildContext context) => ChunkyBox(
    fill: context.z.surface,
    depth: 0,
    radius: 10,
    borderWidth: ZGame.outlineInner,
    highlight: false,
    padding: _padding,
    alignment: Alignment.center,
    child: Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: textStyle(context),
    ),
  );
}

/// Where seat [i]'s bubble goes: touching their name card (beside it, under it
/// or over it), inside the table, and where it hides the least of the chain and
/// of the other seats, and keeps off the bubbles in [taken]. [measure] is the bubble's size at a greatest width.
Rect partyTauntRect(
  PartyTableLayout layout,
  int i, {
  required Size Function(double maxWidth) measure,
  Iterable<Rect> taken = const [],
}) {
  const gap = 2.0;
  final bounds = (Offset.zero & layout.size).deflate(2);
  final seat = layout.seats[i];
  final card = partyCardRect(seat, layout.metrics);
  final face = Rect.fromCircle(
    center: seat.disc,
    radius: layout.metrics.disc / 2,
  );

  double hidden(Rect at) {
    double area(Rect other) {
      final o = at.intersect(other);
      return o.width <= 0 || o.height <= 0 ? 0 : o.width * o.height;
    }

    // Their own name before all: it says who is talking.
    var cost = 3 * area(layout.middle) + 40 * area(card) + 2 * area(face);
    for (var j = 0; j < layout.seats.length; j++) {
      if (j != i) cost += 3 * area(layout.seats[j].rect);
    }
    for (final other in taken) {
      cost += 6 * area(other);
    }
    return cost;
  }

  Rect? best;
  var least = double.infinity;
  for (final width in const [150.0, 118.0, 88.0]) {
    final size = measure(math.min(width, bounds.width));
    final beside = card.center.dy - size.height / 2;
    final centred = card.center.dx - size.width / 2;
    for (final at in [
      Offset(card.left - gap - size.width, beside),
      Offset(card.right + gap, beside),
      Offset(centred, card.bottom + gap),
      Offset(centred, card.top - gap - size.height),
    ]) {
      final rect =
          Offset(
            at.dx.clamp(
              bounds.left,
              math.max(bounds.left, bounds.right - size.width),
            ),
            at.dy.clamp(
              bounds.top,
              math.max(bounds.top, bounds.bottom - size.height),
            ),
          ) &
          size;
      final cost = hidden(rect);
      // The first of equals: beside the name, on as few lines as possible.
      if (cost < least - 1) {
        least = cost;
        best = rect;
      }
    }
  }
  return best!;
}
