import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Where everything sits at a round table. Pure geometry (no widgets), so it
/// can be tested for every seat count and table size.

/// Where a seat's card is, seen from its disc.
enum PartySeatShape { cardBelow, cardAbove, cardBeside }

/// One size of seat. [card] is the name plate, one or two lines tall.
class PartySeatMetrics {
  final double ring;
  final double disc;
  final double cardWidth;
  final double cardHeight;
  final double nameSize;
  final double countSize;

  /// Width of the card when it stands beside the disc.
  final double sideCardWidth;

  const PartySeatMetrics({
    required this.ring,
    required this.disc,
    required this.cardWidth,
    required this.cardHeight,
    required this.nameSize,
    required this.countSize,
    required this.sideCardWidth,
  });

  /// The card tucks this far under the disc's ring.
  static const overlap = 6.0;

  /// [twoLines]: the card carries a number under the name (race).
  static PartySeatMetrics large({required bool twoLines}) => PartySeatMetrics(
    ring: 58,
    disc: 44,
    cardWidth: 88,
    cardHeight: twoLines ? 48 : 26,
    nameSize: 12.5,
    countSize: 20,
    sideCardWidth: 66,
  );

  static PartySeatMetrics roomy({required bool twoLines}) => PartySeatMetrics(
    ring: 52,
    disc: 40,
    cardWidth: 82,
    cardHeight: twoLines ? 44 : 24,
    nameSize: 12,
    countSize: 18,
    sideCardWidth: 62,
  );

  static PartySeatMetrics medium({required bool twoLines}) => PartySeatMetrics(
    ring: 46,
    disc: 34,
    cardWidth: 74,
    cardHeight: twoLines ? 39 : 23,
    nameSize: 11,
    countSize: 15.5,
    sideCardWidth: 60,
  );

  static PartySeatMetrics small({required bool twoLines}) => PartySeatMetrics(
    ring: 38,
    disc: 28,
    cardWidth: 66,
    cardHeight: twoLines ? 36 : 22,
    nameSize: 10.5,
    countSize: 14,
    sideCardWidth: 56,
  );
}

/// One seat placed on the table.
class PartySeatSpot {
  /// Radians clockwise on screen from 6 o'clock.
  final double angle;

  /// Centre of the disc.
  final Offset disc;
  final PartySeatShape shape;

  /// [PartySeatShape.cardBeside]: -1 the card is left of the disc, 1 right.
  final int cardSide;

  /// Everything the seat covers.
  final Rect rect;

  const PartySeatSpot({
    required this.angle,
    required this.disc,
    required this.shape,
    required this.cardSide,
    required this.rect,
  });
}

/// The room of a seat's name card (the card itself may be narrower).
Rect partyCardRect(PartySeatSpot spot, PartySeatMetrics m) {
  final r = spot.rect;
  return switch (spot.shape) {
    PartySeatShape.cardBelow => Rect.fromLTRB(
      r.left,
      r.bottom - m.cardHeight,
      r.right,
      r.bottom,
    ),
    PartySeatShape.cardAbove => Rect.fromLTRB(
      r.left,
      r.top,
      r.right,
      r.top + m.cardHeight,
    ),
    PartySeatShape.cardBeside => Rect.fromLTWH(
      spot.cardSide < 0 ? r.left : r.right - m.sideCardWidth,
      spot.disc.dy - m.cardHeight / 2,
      m.sideCardWidth,
      m.cardHeight,
    ),
  };
}

/// How much room the middle of the table has to have.
typedef PartyNeed = Size;

class PartyTableLayout {
  /// The size the table is laid out at; shown scaled by [scale].
  final Size size;
  final double scale;
  final PartySeatMetrics metrics;

  /// In turn order, clockwise from the local player at the bottom.
  final List<PartySeatSpot> seats;

  /// The circle (or ellipse) through the seats.
  final Offset tableCentre;
  final double rx;
  final double ry;

  /// The room for the chain: around [tableCentre], clear of every seat.
  final Rect middle;

  const PartyTableLayout({
    required this.size,
    required this.scale,
    required this.metrics,
    required this.seats,
    required this.tableCentre,
    required this.rx,
    required this.ry,
    required this.middle,
  });

  Offset pointAt(double angle) =>
      partyTablePoint(tableCentre, rx, ry, angle);

  static const _margin = 4.0;
  static const _bottom = 6.0;

  /// Lays [count] seats out in [size].
  ///
  /// [needs] lists what the middle should hold, best first. For each, the seat
  /// sizes are tried from large to small before settling for less, so the
  /// cards shrink before the middle loses anything. A table too small for any
  /// of them is drawn small and scaled down.
  factory PartyTableLayout.solve({
    required Size size,
    required int count,
    required bool twoLines,
    required List<PartyNeed> needs,
    bool rtl = true,
    bool restOnBottom = true,
  }) {
    final medium = PartySeatMetrics.medium(twoLines: twoLines);
    final small = PartySeatMetrics.small(twoLines: twoLines);
    // (size, whether the seats near 12 and 6 o'clock turn sideways). Upright
    // cards shrink first; a short table is what turns them sideways.
    final options = [
      (PartySeatMetrics.large(twoLines: twoLines), false),
      (PartySeatMetrics.roomy(twoLines: twoLines), false),
      (medium, false),
      (medium, true),
      (small, true),
    ];

    PartyTableLayout? fit(Size at, double scale, PartyNeed need) {
      for (final (metrics, beside) in options) {
        final layout = _place(
          at,
          scale,
          count,
          metrics,
          beside,
          need,
          rtl,
          restOnBottom,
        );
        if (layout != null &&
            layout.middle.width >= need.width &&
            layout.middle.height >= need.height) {
          return layout;
        }
      }
      return null;
    }

    for (final need in needs) {
      final layout = fit(size, 1, need);
      if (layout != null) return layout;
    }
    for (final scale in const [.9, .8, .7, .6, .5]) {
      final layout = fit(size / scale, scale, needs.last);
      if (layout != null) return layout;
    }
    // Hopelessly small: the smallest seats, whatever fits.
    return _place(
          size / .5,
          .5,
          count,
          small,
          true,
          needs.last,
          rtl,
          restOnBottom,
        ) ??
        _place(
          const Size(360, 420),
          size.height / 420,
          count,
          small,
          true,
          needs.last,
          rtl,
          restOnBottom,
        )!;
  }

  static PartyTableLayout? _place(
    Size size,
    double scale,
    int count,
    PartySeatMetrics m,
    bool turnSideways,
    PartyNeed need,
    bool rtl,
    bool restOnBottom,
  ) {
    final angles = [for (var i = 0; i < count; i++) 2 * math.pi * i / count];
    final shapes = [
      for (final a in angles)
        turnSideways && math.cos(a).abs() >= .75
            ? PartySeatShape.cardBeside
            : math.cos(a) < -.25
            ? PartySeatShape.cardAbove
            : PartySeatShape.cardBelow,
    ];

    // Each seat measured around its disc centre.
    PartySeatSpot spot(int i, Offset disc) {
      final angle = angles[i];
      final half = m.ring / 2;
      switch (shapes[i]) {
        case PartySeatShape.cardBelow:
        case PartySeatShape.cardAbove:
          final below = shapes[i] == PartySeatShape.cardBelow;
          final width = math.max(m.cardWidth, m.ring);
          final height = m.ring + m.cardHeight - PartySeatMetrics.overlap;
          return PartySeatSpot(
            angle: angle,
            disc: disc,
            shape: shapes[i],
            cardSide: 0,
            rect: Rect.fromLTWH(
              disc.dx - width / 2,
              below ? disc.dy - half : disc.dy + half - height,
              width,
              height,
            ),
          );
        case PartySeatShape.cardBeside:
          final width = m.ring + m.sideCardWidth - PartySeatMetrics.overlap;
          final height = math.max(m.ring, m.cardHeight);
          final sin = math.sin(angle);
          // At 12 and 6 the pair is centred on the table, disc first; off
          // centre the disc stays on the ring and the card points outward.
          final centred = sin.abs() < .01;
          final side = centred ? (rtl ? -1 : 1) : (sin > 0 ? -1 : 1);
          final at =
              centred ? Offset(disc.dx - side * (width / 2 - half), disc.dy)
                  : disc;
          return PartySeatSpot(
            angle: angle,
            disc: at,
            shape: shapes[i],
            cardSide: side,
            rect: Rect.fromLTWH(
              side < 0 ? at.dx + half - width : at.dx - half,
              at.dy - height / 2,
              width,
              height,
            ),
          );
      }
    }

    final cx = size.width / 2;
    final around = [for (var i = 0; i < count; i++) spot(i, Offset.zero)];
    final up = [for (final s in around) -s.rect.top];
    final down = [for (final s in around) s.rect.bottom];

    // The widest the table can be before a seat leaves the screen.
    var rxMax = size.width;
    for (var i = 0; i < count; i++) {
      final sin = math.sin(angles[i]);
      if (sin.abs() < .01) continue;
      final outward = sin > 0 ? -around[i].rect.left : around[i].rect.right;
      rxMax = math.min(rxMax, (cx - _margin - outward) / sin.abs());
    }

    // The table rests on the bottom edge: the local player sits right above
    // the input.
    double centreY(double ry) => [
      for (var i = 0; i < count; i++)
        size.height - _bottom - down[i] - ry * math.cos(angles[i]),
    ].reduce(math.min);

    bool clearsTop(double ry) {
      final cy = centreY(ry);
      // With nobody at 12 o'clock an arrow rides the very top of the ring.
      if (cy - ry < _margin + 10) return false;
      for (var i = 0; i < count; i++) {
        if (cy + ry * math.cos(angles[i]) - up[i] < _margin) return false;
      }
      return true;
    }

    var low = 0.0;
    var high = size.height;
    for (var i = 0; i < 24; i++) {
      final mid = (low + high) / 2;
      clearsTop(mid) ? low = mid : high = mid;
    }
    final ryMax = low;
    if (rxMax <= 0 || ryMax <= 0) return null;

    // A circle where there is height for it, an ellipse where the area is
    // wider than tall.
    final double rx;
    final double ry;
    if (size.height >= size.width) {
      rx = ry = math.min(rxMax, ryMax);
    } else {
      rx = rxMax;
      ry = math.min(ryMax, rxMax);
    }
    var centre = Offset(cx, centreY(ry));
    List<PartySeatSpot> seatsAround() => [
      for (var i = 0; i < count; i++)
        spot(i, partyTablePoint(centre, rx, ry, angles[i])),
    ];
    var seats = seatsAround();
    if (!restOnBottom) {
      // Nothing under the table to sit against: centre it in the height.
      final top = [
        centre.dy - ry - 10,
        for (final s in seats) s.rect.top,
      ].reduce(math.min);
      final slack = math.max(0.0, top - _margin);
      centre = centre.translate(0, -slack / 2);
      seats = seatsAround();
    }
    for (var i = 0; i < count; i++) {
      for (var j = i + 1; j < count; j++) {
        if (seats[i].rect.deflate(.5).overlaps(seats[j].rect.deflate(.5))) {
          return null;
        }
      }
    }

    Rect middleOf(double width) {
      var top = _margin;
      var bottom = size.height - _bottom;
      final left = centre.dx - width / 2;
      final right = centre.dx + width / 2;
      for (final s in seats) {
        if (s.rect.right <= left || s.rect.left >= right) continue;
        if (s.rect.center.dy < centre.dy) {
          top = math.max(top, s.rect.bottom);
        } else {
          bottom = math.min(bottom, s.rect.top);
        }
      }
      // Also inside the ring, clear of an arrow with no seat behind it.
      final inside = ry - 12;
      final roomUp = math.max(0.0, math.min(centre.dy - top - 4, inside));
      final roomDown = math.max(0.0, math.min(bottom - centre.dy - 4, inside));
      // Centred on the table; a lopsided gap may shift it a little.
      final least = math.min(roomUp, roomDown);
      return Rect.fromLTRB(
        left,
        centre.dy - math.min(roomUp, least + 32),
        right,
        centre.dy + math.min(roomDown, least + 32),
      );
    }

    // As wide as it can be without losing height the chain would use.
    var middle = middleOf(need.width);
    final keep = math.min(need.height, middle.height);
    for (final width in const [200.0, 170.0, 150.0]) {
      if (width <= need.width || width > size.width - 2 * _margin) continue;
      final wider = middleOf(width);
      if (wider.height >= keep) {
        middle = wider;
        break;
      }
    }

    return PartyTableLayout(
      size: size,
      scale: scale,
      metrics: m,
      seats: seats,
      tableCentre: centre,
      rx: rx,
      ry: ry,
      middle: middle,
    );
  }
}

/// The point of the table at [angle]: radians clockwise on screen from
/// 6 o'clock.
Offset partyTablePoint(Offset centre, double rx, double ry, double angle) =>
    Offset(
      centre.dx - rx * math.sin(angle),
      centre.dy + ry * math.cos(angle),
    );
