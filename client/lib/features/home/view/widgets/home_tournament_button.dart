import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/features/tournament/data/home_tournament.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_copy.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// The round «تورنمنت» button of Home (canvas 21p–21r, `ZHome3A` with
/// `tournament=soon|registered|live`). Above the indigo trophy disc sits a
/// countdown pill (or the coral «زنده · دور N» pill), the corner badge says
/// where the player stands (coral dot: not in yet; teal check: in), and the
/// «تورنمنت» label sits below. With no tournament on the calendar ([module] null) the
/// button keeps its place and look, just without the pill and the badge.
class HomeTournamentButton extends StatelessWidget {
  final HomeTournamentModule? module;
  final TournamentNow now;
  final VoidCallback onTap;

  const HomeTournamentButton({
    super.key,
    required this.module,
    required this.now,
    required this.onTap,
  });

  static const label = 'تورنمنت';

  /// Column width, as the design's 96px anchor; the hero places it at left 12.
  static const width = 96.0;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final module = this.module;
    final live = module?.mode == HomeTournamentMode.live;
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        container: true,
        label: _semantics(),
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (live)
                TournamentChip(
                  text: 'زنده · دور ${toPersianDigits(module!.round ?? 1)}',
                  fill: z.coral,
                  color: zs.onCoralSm,
                  fontSize: 11.5,
                  border: 2.5,
                  icon: TournamentLiveDot(color: zs.onCoralSm),
                )
              else if (module == null)
                // Same height as the countdown pill, so the disc stays put.
                const SizedBox(height: 22)
              else
                TournamentTicker(
                  now: now,
                  builder:
                      (context, t) => TournamentChip(
                        text: tournamentHmsLabel(
                          (module.countdownTo ?? t).difference(t),
                        ),
                        fill: z.inkSurface,
                        color: z.onInkSurface,
                        fontSize: 12,
                        tabular: true,
                        icon: TournamentIcons.clock(z.onInkSurface),
                      ),
                ),
              const SizedBox(height: 5),
              SizedBox(
                width: 66,
                height: 66 + ZGame.depthMd,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (live)
                      const Positioned(
                        left: -9,
                        top: -9,
                        child: _LiveGlow(size: 66 + 18),
                      ),
                    ChunkyPressable(
                      depth: ZGame.depthMd,
                      onTap: onTap,
                      builder:
                          (context, depth, pressed) => ChunkyBox(
                            fill: z.indigo,
                            deep: z.indigoDeep,
                            circle: true,
                            depth: depth,
                            width: 66,
                            height: 66,
                            alignment: Alignment.center,
                            child: SizedBox(
                              width: 38,
                              height: 38,
                              child: FittedBox(
                                child: TournamentIcons.trophy(
                                  z.amber,
                                  zs.outline,
                                ),
                              ),
                            ),
                          ),
                    ),
                    if (module?.mode == HomeTournamentMode.soon)
                      Positioned(
                        left: -6,
                        top: -6,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: z.coral,
                            shape: BoxShape.circle,
                            border: Border.all(color: z.surface, width: 3),
                          ),
                        ),
                      ),
                    if (module?.mode == HomeTournamentMode.registered)
                      Positioned(
                        left: -6,
                        top: -4,
                        child: Container(
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: z.teal,
                            shape: BoxShape.circle,
                            border: Border.all(color: zs.outline, width: 2.5),
                          ),
                          child: TournamentIcons.check(
                            zs.onTealSm,
                            size: 13,
                            width: 4,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // The disc's solid edge is inside its box; the design's gap + label margin
              // add up to 10 below the disc's top edge line.
              const SizedBox(height: 5),
              TournamentChip(
                text: label,
                fill: z.surface,
                color: z.ink,
                height: 24,
                fontSize: 13,
                hPad: 12,
                border: 2.5,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _semantics() => switch (module?.mode) {
    HomeTournamentMode.live => 'تورنمنت، زنده، دور ${module!.round ?? 1}',
    HomeTournamentMode.registered => 'تورنمنت، ثبت‌نام کرده‌ای',
    HomeTournamentMode.soon => 'تورنمنت، ثبت‌نام باز است',
    null => 'تورنمنت، الان تورنمنتی نیست',
  };
}

/// The coral halo behind the disc while a round is live (canvas `glow`: scale
/// .92 ↔ 1.08, opacity .8 ↔ 1 over 1.6 s, on a .5-opacity radial).
class _LiveGlow extends StatefulWidget {
  final double size;

  const _LiveGlow({required this.size});

  @override
  State<_LiveGlow> createState() => _LiveGlowState();
}

class _LiveGlowState extends State<_LiveGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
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
  Widget build(BuildContext context) {
    final coral = context.z.coral;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          // Still (reduced motion, goldens): the design's resting frame, a
          // .5-opacity radial at scale 1.
          final animating = _c.isAnimating;
          final t = Curves.easeInOut.transform(_c.value);
          return Opacity(
            opacity: animating ? 0.5 * (0.8 + 0.2 * t) : 0.5,
            child: Transform.scale(
              scale: animating ? 0.92 + 0.16 * t : 1,
              child: child,
            ),
          );
        },
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              // CSS «coral 0 40%, transparent 70%» of the farthest corner.
              colors: [coral, coral, coral.withValues(alpha: 0)],
              stops: const [0, 0.4, 0.7],
              radius: 0.7071,
            ),
          ),
        ),
      ),
    );
  }
}
