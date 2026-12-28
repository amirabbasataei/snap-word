import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_direction_ring.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_table_layout.dart';

/// A round table: the seats at equal angles with the local player at the
/// bottom, the dashed circle through them and the middle. Used by the game and
/// the waiting room.
class PartyTable extends StatefulWidget {
  final int seats;

  /// Whether the seat cards carry a second line.
  final bool twoLines;

  /// What the middle should hold, best first (see [PartyTableLayout.solve]).
  /// [tight] is true on short tables.
  final List<PartyNeed> Function(bool tight) needs;

  /// The seat at index `i` of the turn order (0 = the local player).
  final Widget Function(int index, PartySeatSpot spot, PartySeatMetrics m)
  seatBuilder;

  /// Laid out in the middle of the table and scaled down if it is bigger.
  final Widget Function(Size size, bool tight) centre;

  /// Null draws no arrows (the waiting room has no direction yet).
  final bool? clockwise;
  final PartyFlight? flight;

  /// Seat index the [flight] lands on.
  final int? flightTo;

  /// The local player sits right above what is under the table (the game's
  /// input); false centres the table in its space.
  final bool restOnBottom;

  /// Drawn over everything, in the table's coordinates.
  final Widget Function(PartyTableLayout layout)? overlay;

  const PartyTable({
    super.key,
    required this.seats,
    required this.twoLines,
    required this.needs,
    required this.seatBuilder,
    required this.centre,
    this.clockwise,
    this.flight,
    this.flightTo,
    this.restOnBottom = true,
    this.overlay,
  });

  /// Tables shorter than this use the smaller chain.
  static const tightBelow = 340.0;

  static const reverseSpin = Duration(milliseconds: 400);

  @override
  State<PartyTable> createState() => _PartyTableState();
}

class _PartyTableState extends State<PartyTable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;

  // Not a lazy field: a waiting table never reads it, so dispose() would be
  // the first to create it, on an element that is already unmounted.
  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: PartyTable.reverseSpin,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(PartyTable old) {
    super.didUpdateWidget(old);
    final flipped =
        old.clockwise != null &&
        widget.clockwise != null &&
        old.clockwise != widget.clockwise;
    if (flipped && !homeReducedMotion(context)) _spin.forward(from: 0);
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Seats are fixed-size game pieces.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.1,
      child: LayoutBuilder(
        builder: (context, c) {
          final tight = c.maxHeight < PartyTable.tightBelow;
          final layout = PartyTableLayout.solve(
            size: c.biggest,
            count: widget.seats,
            twoLines: widget.twoLines,
            needs: widget.needs(tight),
            rtl: rtl,
            restOnBottom: widget.restOnBottom,
          );
          final table = SizedBox(
            width: layout.size.width,
            height: layout.size.height,
            child: _table(context, layout, tight),
          );
          return layout.scale == 1
              ? table
              : FittedBox(fit: BoxFit.contain, child: table);
        },
      ),
    );
  }

  Widget _table(BuildContext context, PartyTableLayout layout, bool tight) {
    final z = context.z;
    final outline = context.zs.outline;
    final clockwise = widget.clockwise;
    final arrows = clockwise == null ? null : partyArrowAngles(layout);
    final flight = widget.flight;
    final flightTo = widget.flightTo;
    final middle = layout.middle;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: CustomPaint(
              painter: PartyRingPainter(
                layout: layout,
                color: outline.withValues(alpha: .4),
              ),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: middle,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: middle.width,
              child: widget.centre(middle.size, tight),
            ),
          ),
        ),
        for (var i = 0; i < layout.seats.length; i++)
          Positioned.fromRect(
            rect: layout.seats[i].rect,
            child: widget.seatBuilder(i, layout.seats[i], layout.metrics),
          ),
        // Above the seats, so the spin passes over them; at rest each arrow
        // sits in a gap.
        if (arrows != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: AnimatedBuilder(
                  animation: _spin,
                  builder:
                      (context, _) => CustomPaint(
                        painter: PartyArrowsPainter(
                          layout: layout,
                          angles: arrows,
                          clockwise: clockwise!,
                          progress:
                              _spin.isAnimating
                                  ? Curves.easeInOut.transform(_spin.value)
                                  : 1,
                          fill: z.amber,
                          outline: outline,
                        ),
                      ),
                ),
              ),
            ),
          ),
        if (clockwise != null)
          Positioned.fromRect(
            rect: middle,
            child: _ReversePop(clockwise: clockwise),
          ),
        if (flight != null && flightTo != null)
          Positioned.fill(
            child: _FlightLayer(
              flight: flight,
              from: middle.center,
              to: layout.seats[flightTo].disc,
            ),
          ),
        if (widget.overlay case final overlay?)
          Positioned.fill(child: overlay(layout)),
      ],
    );
  }
}

/// «برعکس!» popping in the middle each time the direction flips, then gone.
class _ReversePop extends StatefulWidget {
  final bool clockwise;

  const _ReversePop({required this.clockwise});

  @override
  State<_ReversePop> createState() => _ReversePopState();
}

class _ReversePopState extends State<_ReversePop>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didUpdateWidget(_ReversePop old) {
    super.didUpdateWidget(old);
    if (old.clockwise != widget.clockwise && !homeReducedMotion(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            if (!_controller.isAnimating) return const SizedBox.shrink();
            final pop = Curves.easeOutBack.transform((t / .25).clamp(0.0, 1.0));
            final fade = t < .8 ? 1.0 : 1 - (t - .8) / .2;
            return Center(
              child: Opacity(
                opacity: fade.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: .5 + .5 * pop,
                  child: ChunkyBox(
                    fill: z.indigo,
                    deep: z.indigoDeep,
                    depth: 5,
                    radius: 18,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 6,
                    ),
                    child: Text(
                      'برعکس!',
                      style: partyText(24, FontWeight.w900, z.onIndigo),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The letters of an accepted word flying from the chain to a player's number.
class _FlightLayer extends StatefulWidget {
  final PartyFlight flight;
  final Offset from;
  final Offset to;

  const _FlightLayer({
    required this.flight,
    required this.from,
    required this.to,
  });

  @override
  State<_FlightLayer> createState() => _FlightLayerState();
}

class _FlightLayerState extends State<_FlightLayer>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  @override
  void didUpdateWidget(_FlightLayer old) {
    super.didUpdateWidget(old);
    if (old.flight.seq != widget.flight.seq && !homeReducedMotion(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final letters = [
      for (final r in widget.flight.word.runes)
        if (r != 0x200C) String.fromCharCode(r),
    ];
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            if (!_controller.isAnimating) return const SizedBox.shrink();
            return Stack(
              children: [
                for (var i = 0; i < letters.length; i++)
                  () {
                    // Each letter leaves a beat after the one before it.
                    final lag = .35 * i / letters.length;
                    final t = Curves.easeIn.transform(
                      ((_controller.value - lag) / (1 - .35)).clamp(0.0, 1.0),
                    );
                    // The first letter starts on the right, as it is read.
                    final spread = ((letters.length - 1) / 2 - i) * 20;
                    final at = Offset.lerp(
                      widget.from + Offset(spread, 0),
                      widget.to,
                      t,
                    )!;
                    return Positioned(
                      left: at.dx - 11,
                      top: at.dy - 11,
                      child: Opacity(
                        opacity: t >= 1 ? 0 : 1,
                        child: ChunkyBox(
                          fill: zs.tile,
                          depth: 2,
                          radius: 7,
                          borderWidth: 2,
                          highlight: false,
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          child: Text(
                            letters[i],
                            style: partyText(
                              12,
                              FontWeight.w900,
                              z.ink,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                    );
                  }(),
              ],
            );
          },
        ),
      ),
    );
  }
}
