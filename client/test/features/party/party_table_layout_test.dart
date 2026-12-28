import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/party/view/widgets/party_chain.dart';
import 'package:wordchain/features/party/view/widgets/party_direction_ring.dart';
import 'package:wordchain/features/party/view/widgets/party_table_layout.dart';
import 'package:wordchain/features/party/view/widgets/party_taunts.dart';

/// The round table's geometry over the table areas phones give it, down to a
/// 360×640 phone that also loses its status and gesture bars.
void main() {
  const sizes = [
    Size(320, 190),
    Size(360, 210),
    Size(360, 249),
    Size(360, 390),
    Size(393, 440),
    Size(412, 560),
  ];

  List<Size> needs(Size size) => PartyChain.needs(size.height < 340);

  // The short phone (360×640 without system bars): the cards shrink until
  // three words fit, at every seat count.
  test('a 360×240 table keeps three words', () {
    for (var count = 3; count <= 6; count++) {
      for (final twoLines in [true, false]) {
        final t = PartyTableLayout.solve(
          size: const Size(360, 240),
          count: count,
          twoLines: twoLines,
          needs: PartyChain.needs(true),
        );
        expect(
          t.middle.height + 3,
          greaterThanOrEqualTo(PartyChain.heightFor(words: 3, tight: true)),
          reason: '$count seats, twoLines $twoLines',
        );
      }
    }
  });

  // The waiting room has no input under it: the table is centred, the local
  // player still at 6 o'clock.
  test('a centred table splits the spare height', () {
    for (var count = 3; count <= 6; count++) {
      final t = PartyTableLayout.solve(
        size: const Size(393, 620),
        count: count,
        twoLines: false,
        needs: const [Size(144, 180)],
        restOnBottom: false,
      );
      final top = [
        t.tableCentre.dy - t.ry - 10,
        for (final s in t.seats) s.rect.top,
      ].reduce(math.min);
      final below = 620 - t.seats.first.rect.bottom;
      expect(below, closeTo(top + 2, 2), reason: '$count seats');
      expect(t.seats.first.rect.center.dx, closeTo(t.tableCentre.dx, .01));
    }
  });

  // What a player says stands by their own card, on the table, and never over
  // the name it belongs to.
  test('a bubble stays by its sender', () {
    for (final size in sizes) {
      for (var count = 3; count <= 6; count++) {
        for (final twoLines in [true, false]) {
          final t = PartyTableLayout.solve(
            size: size,
            count: count,
            twoLines: twoLines,
            needs: needs(size),
          );
          for (var i = 0; i < count; i++) {
            // One line of a short taunt, and three of a long one.
            for (final area in [70.0 * 22, 330.0 * 22]) {
              final rect = partyTauntRect(
                t,
                i,
                measure: (max) {
                  final width = math.min(max, area / 22);
                  return Size(width, (area / 22 / width).ceil() * 16 + 6);
                },
              );
              expect(
                (Offset.zero & t.size).expandToInclude(rect),
                Offset.zero & t.size,
              );
              final card = partyCardRect(t.seats[i], t.metrics);
              final reason =
                  '$count seats, $size, seat $i, twoLines $twoLines: '
                  '$rect by $card';
              expect(rect.overlaps(card.inflate(4)), isTrue, reason: reason);
              expect(rect.overlaps(card.deflate(4)), isFalse, reason: reason);
            }
          }
        }
      }
    }
  });

  for (final size in sizes) {
    for (var count = 3; count <= 6; count++) {
      for (final twoLines in [true, false]) {
        test('$count seats in $size, ${twoLines ? 'race' : 'names only'}', () {
          final t = PartyTableLayout.solve(
            size: size,
            count: count,
            twoLines: twoLines,
            needs: needs(size),
          );
          final centre = t.tableCentre;

          // Equal angles on the circle, the local player at 6 o'clock.
          for (var i = 0; i < count; i++) {
            expect(t.seats[i].angle, closeTo(2 * math.pi * i / count, 1e-9));
          }
          expect(t.seats.first.rect.center.dx, closeTo(centre.dx, .01));
          for (final s in t.seats.skip(1)) {
            expect(s.disc.dy, lessThan(t.seats.first.disc.dy + 1));
          }

          // Mirrored pairs are mirror images (a seat at 12 o'clock is its own,
          // so its box is centred).
          for (var i = 1; i < count; i++) {
            final a = t.seats[i].rect.center;
            final b = t.seats[count - i].rect.center;
            expect(a.dx - centre.dx, closeTo(centre.dx - b.dx, .01));
            expect(a.dy, closeTo(b.dy, .01));
          }

          // A circle where the area is tall, squashed where it is wide.
          if (t.size.height >= t.size.width) {
            expect(t.ry, closeTo(t.rx, .01));
          } else {
            expect(t.ry, lessThanOrEqualTo(t.rx + .01));
          }

          // Nothing leaves the table or covers anything else.
          for (var i = 0; i < count; i++) {
            final r = t.seats[i].rect;
            expect(r.left, greaterThanOrEqualTo(-.01));
            expect(r.right, lessThanOrEqualTo(t.size.width + .01));
            expect(r.top, greaterThanOrEqualTo(-.01));
            expect(r.bottom, lessThanOrEqualTo(t.size.height + .01));
            expect(r.deflate(1).overlaps(t.middle), isFalse);
            for (var j = i + 1; j < count; j++) {
              expect(r.deflate(.5).overlaps(t.seats[j].rect), isFalse);
            }
          }

          // Room for at least the newest words.
          expect(
            t.middle.height,
            greaterThanOrEqualTo(needs(size).last.height),
          );

          // Room above the ring for an arrowhead.
          expect(centre.dy - t.ry, greaterThanOrEqualTo(13.9));

          // The chain stays inside the ring, clear of its arrowheads.
          expect(t.middle.top, greaterThanOrEqualTo(centre.dy - t.ry + 11.9));

          // At least an arrow each way, so the direction can be read.
          expect(
            partyArrowAngles(t).nonNulls.length,
            greaterThanOrEqualTo(2),
          );
        });
      }
    }
  }
}
