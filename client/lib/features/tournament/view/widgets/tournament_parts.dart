import 'dart:async';

import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_ribbon_title.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';

/// The clock the tournament pages count against; tests inject a fixed one.
typedef TournamentNow = DateTime Function();

/// A canvas text style: Vazirmatn at [size]/[weight], CSS-style line box
/// ([height] × size, leading split evenly), optional tabular digits.
TextStyle tournamentText(
  double size,
  FontWeight weight,
  Color color, {
  double? height,
  bool tabular = false,
  List<Shadow>? shadows,
}) => TextStyle(
  fontFamily: 'Vazirmatn',
  fontSize: size,
  fontWeight: weight,
  color: color,
  // Unset is CSS `line-height: normal`, which Chrome lays out at 1.5625 em
  // for Vazirmatn (25 dp at 16).
  height: height ?? 1.5625,
  leadingDistribution: TextLeadingDistribution.even,
  fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
  shadows: shadows,
);

/// An accent's fill, deep edge and the colour of text/icons on it.
extension TournamentTintColors on BuildContext {
  (Color fill, Color deep, Color on) tournamentTint(TournamentTint t) {
    final z = this.z;
    return switch (t) {
      TournamentTint.indigo => (z.indigo, z.indigoDeep, z.onIndigo),
      TournamentTint.coral => (z.coral, z.coralDeep, zs.onCoralSm),
      TournamentTint.teal => (z.teal, z.tealDeep, zs.onTealSm),
      TournamentTint.amber => (z.amber, z.amberDeep, z.onAmber),
    };
  }
}

/// A round avatar in the canvas' bracket/seat style: outlined disc with the
/// top-half highlight over the accent, the player's initial inside.
class TournamentDisc extends StatelessWidget {
  final double size;
  final TournamentTint tint;
  final String text;
  final double fontSize;
  final double border;

  /// The player's own marker: a [ring] colour drawn [ringSpread] outside.
  final Color? ring;
  final double ringSpread;

  /// Knocked out: faded and grey.
  final bool dead;

  /// Extra shadows (the champion disc's depth edge).
  final List<BoxShadow> shadows;

  const TournamentDisc({
    super.key,
    required this.size,
    required this.tint,
    required this.text,
    this.fontSize = 12,
    this.border = ZGame.outlineInner,
    this.ring,
    this.ringSpread = 2.5,
    this.dead = false,
    this.shadows = const [],
  });

  @override
  Widget build(BuildContext context) {
    final (fill, _, on) = context.tournamentTint(tint);
    final zs = context.zs;
    Widget disc = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: zs.outline, width: border),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.alphaBlend(zs.hi, fill), fill],
          stops: const [0, .6],
        ),
        boxShadow: [
          if (ring != null && !dead)
            BoxShadow(color: ring!, spreadRadius: ringSpread),
          ...shadows,
        ],
      ),
      child: Text(
        text,
        style: tournamentText(fontSize, FontWeight.w900, on, height: 1),
      ),
    );
    if (dead) {
      disc = Opacity(
        opacity: .38,
        child: ColorFiltered(colorFilter: grayscale, child: disc),
      );
    }
    return disc;
  }

  static const grayscale = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ]);
}

/// A pill: [fill] background, optional outline, one line of text.
class TournamentChip extends StatelessWidget {
  final String text;
  final double height;
  final double fontSize;
  final double hPad;
  final Color fill;
  final Color color;

  /// Outline width; 0 draws none.
  final double border;
  final Widget? icon;

  /// Tabular digits (the countdown pills).
  final bool tabular;

  const TournamentChip({
    super.key,
    required this.text,
    required this.fill,
    required this.color,
    this.height = 22,
    this.fontSize = 10.5,
    this.hPad = 9,
    this.border = 0,
    this.icon,
    this.tabular = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: hPad),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
        border:
            border > 0
                ? Border.all(color: context.zs.outline, width: border)
                : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[icon!, const SizedBox(width: 5)],
          Text(
            text,
            style: tournamentText(
              fontSize,
              FontWeight.w900,
              color,
              height: 1,
              tabular: tabular,
            ),
          ),
        ],
      ),
    );
  }
}

/// The white page card: 3 px outline, solid [depth] edge, no highlight.
class TournamentCard extends StatelessWidget {
  final double radius;
  final double depth;
  final EdgeInsetsGeometry padding;
  final Widget child;

  const TournamentCard({
    super.key,
    required this.child,
    this.radius = 20,
    this.depth = 5,
    this.padding = const EdgeInsets.all(14),
  });

  @override
  Widget build(BuildContext context) => ChunkyBox(
    fill: context.z.surface,
    depth: depth,
    radius: radius,
    highlight: false,
    padding: padding,
    child: child,
  );
}

/// A chunky button whose layout height is exactly [height]: the solid edge
/// hangs below it like the canvas' box-shadow (which takes no layout space),
/// and pressing sinks the face onto the shortened edge.
class TournamentButton extends StatelessWidget {
  final double height;
  final double radius;
  final double depth;
  final Color fill;
  final Color deep;
  final bool highlight;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Widget child;

  const TournamentButton({
    super.key,
    required this.fill,
    required this.deep,
    required this.child,
    required this.onTap,
    this.height = 54,
    this.radius = 20,
    this.depth = 5,
    this.highlight = true,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: OverflowBox(
        alignment: AlignmentDirectional.topCenter,
        minHeight: 0,
        maxHeight: height + depth + ZGame.outline,
        child: ChunkyPressable(
          depth: depth,
          onTap: onTap,
          semanticLabel: semanticLabel,
          builder:
              (context, edge, pressed) => ChunkyBox(
                fill: fill,
                deep: deep,
                depth: edge,
                radius: radius,
                height: height,
                highlight: highlight,
                alignment: Alignment.center,
                child: child,
              ),
        ),
      ),
    );
  }
}

/// A button label: the canvas' text with its 2 px depth-coloured drop shadow.
Widget tournamentButtonLabel(
  String text,
  double size,
  Color color, {
  Color? shadow,
}) => Text(
  text,
  maxLines: 1,
  style: tournamentText(
    size,
    FontWeight.w900,
    color,
    height: 1,
    shadows:
        shadow == null
            ? null
            : [Shadow(color: shadow, offset: const Offset(0, 2))],
  ),
);

/// The header of every tournament page: back button, the indigo ribbon title and
/// the info button (44×44, 3 px outline, 3 px edge). [onInfo] null leaves the
/// info button as drawn but inert.
class TournamentHeader extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final VoidCallback? onInfo;

  const TournamentHeader({
    super.key,
    required this.title,
    required this.onBack,
    this.onInfo,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 0),
      child: Row(
        children: [
          _IconButton(
            onTap: onBack,
            semanticLabel: 'بازگشت',
            child: TournamentIcons.back(z.ink),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Center(
              // The plate's solid edge hangs below the 44 dp row like the
              // canvas' box-shadow, so it must not add to the row's height.
              child: SizedBox(
                height: 44,
                child: OverflowBox(
                  alignment: AlignmentDirectional.topCenter,
                  minHeight: 0,
                  maxHeight: 60,
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: ZRibbonTitle(
                      title,
                      accent: ZDialogAccent.indigo,
                      expand: false,
                      horizontalPadding: 22,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _IconButton(
            onTap: onInfo,
            semanticLabel: 'راهنما',
            child: TournamentIcons.info(z.ink),
          ),
        ],
      ),
    );
  }
}

class _IconButton extends StatelessWidget {
  final VoidCallback? onTap;
  final String semanticLabel;
  final Widget child;

  const _IconButton({
    required this.onTap,
    required this.semanticLabel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    Widget face(double depth) => ChunkyBox(
      fill: z.surface,
      depth: depth,
      radius: 14,
      highlight: false,
      width: 44,
      height: 44,
      alignment: Alignment.center,
      child: child,
    );
    // The ribbon tails reach 20 dp out of the plate, so the row is 44 tall:
    // the edge hangs below like the canvas' shadow.
    return SizedBox(
      width: 44,
      height: 44,
      child:
          onTap == null
              ? Semantics(label: semanticLabel, child: face(ZGame.depthSm))
              : OverflowBox(
                alignment: AlignmentDirectional.topCenter,
                minHeight: 0,
                maxHeight: 44 + ZGame.depthSm + ZGame.outline,
                child: ChunkyPressable(
                  depth: ZGame.depthSm,
                  onTap: onTap,
                  semanticLabel: semanticLabel,
                  builder: (context, depth, _) => face(depth),
                ),
              ),
    );
  }
}

/// The bar pinned under a page's cards: 16 dp side padding, 12 above and 18
/// below, on a ground that fades in over its first 14 dp (`transparent →
/// sky3`), so the scrolling cards seem to slip under it.
class TournamentBottomBar extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const TournamentBottomBar({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 18),
  });

  @override
  Widget build(BuildContext context) {
    final sky = context.zs.sky3;
    return SizedBox(
      width: double.infinity,
      child: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                Container(
                  height: 14,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [sky.withValues(alpha: 0), sky],
                    ),
                  ),
                ),
                Expanded(child: ColoredBox(color: sky)),
              ],
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

/// Fades [child] 1 → .3 and back (the canvas' `live` loop, 700 ms); still
/// under reduced motion.
class TournamentBlink extends StatefulWidget {
  final Widget child;

  const TournamentBlink({super.key, required this.child});

  @override
  State<TournamentBlink> createState() => _TournamentBlinkState();
}

class _TournamentBlinkState extends State<TournamentBlink>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (homeReducedMotion(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(begin: 1, end: .3).animate(_c),
    child: widget.child,
  );
}

/// A small filled dot that blinks (the «زنده» pill's marker).
class TournamentLiveDot extends StatelessWidget {
  final Color color;
  final double size;

  const TournamentLiveDot({super.key, required this.color, this.size = 7});

  @override
  Widget build(BuildContext context) => TournamentBlink(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}

/// Rebuilds [builder] every second with the current time from [now]; the
/// countdowns of the tournament pages hang off it. Nothing polls the server.
class TournamentTicker extends StatefulWidget {
  final TournamentNow now;
  final Widget Function(BuildContext context, DateTime now) builder;

  const TournamentTicker({super.key, required this.now, required this.builder});

  @override
  State<TournamentTicker> createState() => _TournamentTickerState();
}

class _TournamentTickerState extends State<TournamentTicker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.now());
}
