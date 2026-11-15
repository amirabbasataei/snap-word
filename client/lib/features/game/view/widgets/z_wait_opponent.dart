import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/avatar_initial.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/core/widgets/dashed_tile.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/core/widgets/z_countdown_ring.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/core/widgets/z_ribbon_title.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';

/// The three looks of the waiting screen (canvas pages 22a–22d).
enum ZWaitPhase {
  /// 22a / 22b: the room is open and the opponent has not come yet.
  waiting,

  /// 22c: the opponent joined; the match opens in a moment.
  found,

  /// 22d: nobody came.
  timeout,
}

/// Canvas `ZWaitOpp` — «منتظر ورود حریف»: shown while a 1v1 room waits for its
/// second player (an invited friend, mostly). A pure view: [ZWaitOpponentGate]
/// owns the timers and decides the [phase] from the match state.
class ZWaitOpponentView extends StatelessWidget {
  final ZWaitPhase phase;

  /// Seconds left of [totalSeconds] while [ZWaitPhase.waiting].
  final int secondsLeft;
  final int totalSeconds;

  final String myName;
  final String opponentName;

  /// [ZWaitPhase.timeout] only: false when the server already cancelled the
  /// room, so waiting longer is not possible (the button and its hint go).
  final bool canWaitMore;

  /// The ✕ in the header and the «بی‌خیال» button. Null makes both inert.
  final VoidCallback? onCancel;

  /// «شروع بازی» of the found state.
  final VoidCallback? onStart;

  /// «کمی دیگه صبر کن» of the timeout state.
  final VoidCallback? onWaitMore;

  const ZWaitOpponentView({
    super.key,
    required this.phase,
    required this.secondsLeft,
    this.totalSeconds = GameConstants.roomWaitTimeoutSec,
    this.myName = '',
    this.opponentName = '',
    this.canWaitMore = true,
    this.onCancel,
    this.onStart,
    this.onWaitMore,
  });

  bool get _late =>
      phase == ZWaitPhase.waiting &&
      secondsLeft <= GameConstants.roomWaitLateSeconds;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Scaffold(
      backgroundColor: z.paper,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(child: HomeSceneBackground()),
          SafeArea(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Column(
                children: [
                  _Enter(
                    kind: _EnterKind.down,
                    delayMs: 0,
                    child: _Header(
                      onClose: phase == ZWaitPhase.found ? null : onCancel,
                    ),
                  ),
                  Expanded(child: _Body(view: this)),
                  _Enter(
                    kind: _EnterKind.up,
                    delayMs: 380,
                    child: _Footer(view: this),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Copy and type
// ---------------------------------------------------------------------------

/// A canvas text style: Vazirmatn at [size]/[weight] with a CSS line box.
TextStyle _t(
  double size,
  FontWeight weight,
  Color color, {
  double height = 1.2,
  List<Shadow>? shadows,
}) => TextStyle(
  fontFamily: 'Vazirmatn',
  fontSize: size,
  fontWeight: weight,
  color: color,
  height: height,
  leadingDistribution: TextLeadingDistribution.even,
  shadows: shadows,
);

Widget _svg(
  String body,
  Color color, {
  required double size,
  required double width,
  String viewBox = '0 0 24 24',
  double? height,
  bool joins = true,
}) => SvgPicture.string(
  '<svg viewBox="$viewBox" fill="none" stroke="${svgHex(color)}" '
  'stroke-width="$width" stroke-linecap="round"'
  '${joins ? ' stroke-linejoin="round"' : ''}>$body</svg>',
  width: size,
  height: height ?? size,
);

const _check = '<path d="M5 12.5l4.5 4.5L19 7.5"/>';

// ---------------------------------------------------------------------------
// Entrance motion (canvas `data-e`, ZMotion.run): 520 ms spring, once.
// ---------------------------------------------------------------------------

enum _EnterKind { down, up, pop }

const _spring = Cubic(.34, 1.56, .64, 1);

class _Enter extends StatefulWidget {
  final _EnterKind kind;
  final int delayMs;
  final Widget child;

  const _Enter({
    required this.kind,
    required this.delayMs,
    required this.child,
  });

  @override
  State<_Enter> createState() => _EnterState();
}

class _EnterState extends State<_Enter> with SingleTickerProviderStateMixin {
  static const _ms = 520;
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null || homeReducedMotion(context)) return;
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.delayMs + _ms),
    )..forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    final total = widget.delayMs + _ms;
    return AnimatedBuilder(
      animation: controller,
      child: widget.child,
      builder: (context, child) {
        final p = ((controller.value * total - widget.delayMs) / _ms).clamp(
          0.0,
          1.0,
        );
        final e = _spring.transform(p);
        final opacity = e.clamp(0.0, 1.0);
        return Opacity(
          opacity: opacity,
          child: switch (widget.kind) {
            _EnterKind.pop => Transform.scale(scale: .6 + .4 * e, child: child),
            _EnterKind.down => Transform.translate(
              offset: Offset(0, -36 * (1 - e)),
              child: child,
            ),
            _EnterKind.up => Transform.translate(
              offset: Offset(0, 28 * (1 - e)),
              child: child,
            ),
          },
        );
      },
    );
  }
}

/// One-shot `pop` (.7 → 1.12 → 1, 420 ms, spring) of a state that just
/// appeared: the check, the teal link.
class _PopIn extends StatefulWidget {
  final Widget child;

  const _PopIn({required this.child});

  @override
  State<_PopIn> createState() => _PopInState();
}

class _PopInState extends State<_PopIn> with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null || homeReducedMotion(context)) return;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  static double scaleAt(double p) =>
      p < .55
          ? .7 + (1.12 - .7) * _spring.transform(p / .55)
          : 1.12 + (1 - 1.12) * _spring.transform((p - .55) / .45);

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    return AnimatedBuilder(
      animation: controller,
      child: widget.child,
      builder:
          (context, child) =>
              Transform.scale(scale: scaleAt(controller.value), child: child),
    );
  }
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _Header extends StatelessWidget {
  final VoidCallback? onClose;

  const _Header({required this.onClose});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    Widget close = ChunkyBox(
      fill: z.surface,
      depth: 3,
      radius: 14,
      highlight: false,
      width: 44,
      height: 44,
      child: Center(
        child: _svg(
          '<path d="M5 5l14 14M19 5L5 19"/>',
          z.ink,
          size: 18,
          width: 3.4,
        ),
      ),
    );
    if (onClose != null) {
      close = Semantics(
        button: true,
        label: 'بی‌خیال',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onClose,
          child: close,
        ),
      );
    } else {
      close = ExcludeSemantics(child: close);
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 0),
      child: Row(
        children: [
          close,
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
                  child: const ZRibbonTitle(
                    'بازی آنلاین',
                    accent: ZDialogAccent.indigo,
                    expand: false,
                    horizontalPadding: 22,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          const SizedBox(width: 44),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Body: mascot on the card, the ring, the two players and the chain
// ---------------------------------------------------------------------------

class _Body extends StatelessWidget {
  final ZWaitOpponentView view;

  const _Body({required this.view});

  @override
  Widget build(BuildContext context) {
    final phase = view.phase;
    final mood = switch (phase) {
      ZWaitPhase.waiting => ZMascotMood.thinking,
      ZWaitPhase.found => ZMascotMood.happy,
      ZWaitPhase.timeout => ZMascotMood.sad,
    };
    const mascotSize = 92.0;
    final mascotHeight = ZMascot.heightFor(mascotSize);
    return LayoutBuilder(
      builder: (context, c) {
        // Centred like the canvas; a short phone scrolls instead of clipping.
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        alignment: Alignment.topCenter,
                        fit: StackFit.passthrough,
                        clipBehavior: Clip.none,
                        children: [
                          // The mascot stands 14 dp into the card.
                          Padding(
                            padding: EdgeInsets.only(top: mascotHeight - 14),
                            child: _Enter(
                              kind: _EnterKind.pop,
                              delayMs: 120,
                              child: _StatusCard(view: view),
                            ),
                          ),
                          Align(
                            alignment: Alignment.topCenter,
                            child: _Enter(
                              kind: _EnterKind.down,
                              delayMs: 60,
                              child: ZMascot(
                                mood: mood,
                                size: mascotSize,
                                shadow: false,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 26),
                      _PlayersRow(view: view),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StatusCard extends StatelessWidget {
  final ZWaitOpponentView view;

  const _StatusCard({required this.view});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final phase = view.phase;
    final (headline, sub) = switch (phase) {
      ZWaitPhase.found => (
        'حریفت اومد!',
        'بازی تا چند لحظه‌ی دیگه شروع می‌شه.',
      ),
      ZWaitPhase.timeout => (
        'حریفت نیومد',
        view.canWaitMore
            ? 'شاید اینترنتش قطع شده. می‌تونی کمی دیگه صبر کنی یا بی‌خیال بشی.'
            : 'شاید اینترنتش قطع شده. بازی لغو شد و سکه‌ای از تو کم نشد.',
      ),
      ZWaitPhase.waiting => (
        'منتظریم حریفت بیاد تو بازی…',
        'اگه تا آخر زمان نیاد، بازی لغو می‌شه.',
      ),
    };
    return ChunkyBox(
      fill: z.surface,
      depth: 6,
      radius: 28,
      highlight: false,
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Ring(view: view),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Column(
              children: [
                Text(
                  headline,
                  textAlign: TextAlign.center,
                  style: _t(21, FontWeight.w900, z.ink, height: 1.35),
                ),
                const SizedBox(height: 5),
                Text(
                  sub,
                  textAlign: TextAlign.center,
                  style: _t(13.5, FontWeight.w700, z.ink60, height: 1.65),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  final ZWaitOpponentView view;

  const _Ring({required this.view});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final phase = view.phase;
    final late = view._late;
    final arc = switch (phase) {
      ZWaitPhase.found => z.teal,
      ZWaitPhase.timeout => zs.track,
      ZWaitPhase.waiting => late ? z.coral : z.amber,
    };
    final progress = switch (phase) {
      ZWaitPhase.found => 1.0,
      ZWaitPhase.timeout => 0.0,
      ZWaitPhase.waiting => view.secondsLeft / view.totalSeconds,
    };
    final center = switch (phase) {
      ZWaitPhase.found => _PopIn(
        child: _svg(_check, zs.tealInk, size: 64, width: 4),
      ),
      ZWaitPhase.timeout => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _svg(
            '<path d="M6 3h12M6 21h12M7 3c0 5 5 6 5 9s-5 4-5 9M17 3c0 5-5 6-5 9s5 4 5 9"/>',
            z.ink60,
            size: 50,
            width: 2.6,
          ),
          const SizedBox(height: 6),
          Text(
            'وقت تمام شد',
            style: _t(12.5, FontWeight.w800, z.ink60, height: 1),
          ),
        ],
      ),
      ZWaitPhase.waiting => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            toPersianDigits(view.secondsLeft),
            style: _t(
              50,
              FontWeight.w900,
              late ? zs.coralInk : z.ink,
              height: 1,
            ),
          ),
          const SizedBox(height: 3),
          Text('ثانیه', style: _t(12.5, FontWeight.w800, z.ink60, height: 1)),
        ],
      ),
    };
    return Semantics(
      label: switch (phase) {
        ZWaitPhase.waiting =>
          '${toPersianDigits(view.secondsLeft)} ثانیه مونده',
        ZWaitPhase.found => 'حریف اومد',
        ZWaitPhase.timeout => 'وقت تمام شد',
      },
      child: ExcludeSemantics(
        child: ZCountdownRing(
          size: 150,
          progress: progress,
          arc: arc,
          child: center,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Me · chain · opponent
// ---------------------------------------------------------------------------

class _PlayersRow extends StatelessWidget {
  final ZWaitOpponentView view;

  const _PlayersRow({required this.view});

  @override
  Widget build(BuildContext context) {
    final phase = view.phase;
    return Row(
      children: [
        Expanded(
          child: _Enter(
            kind: _EnterKind.up,
            delayMs: 260,
            child: _MeCard(name: view.myName),
          ),
        ),
        SizedBox(width: 76, height: 28, child: _Chain(phase: phase)),
        Expanded(
          child: _Enter(
            kind: _EnterKind.up,
            delayMs: 320,
            child: _OpponentCard(phase: phase, name: view.opponentName),
          ),
        ),
      ],
    );
  }
}

class _MeCard extends StatelessWidget {
  final String name;

  const _MeCard({required this.name});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    return MergeSemantics(
      child: ChunkyBox(
        fill: z.surface,
        depth: 4,
        radius: 18,
        highlight: false,
        padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ChunkyBox(
              fill: z.indigo,
              depth: 3,
              circle: true,
              width: 52,
              height: 52,
              child: Center(
                child: Text(
                  avatarInitial(name),
                  style: _t(23, FontWeight.w900, z.onIndigo, height: 1),
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text('تو', style: _t(14.5, FontWeight.w900, z.ink)),
            const SizedBox(height: 5),
            _Chip(
              text: 'آماده',
              fill: z.teal,
              ink: zs.onTealSm,
              outlined: true,
              leading: _svg(_check, zs.onTealSm, size: 11, width: 4.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _OpponentCard extends StatelessWidget {
  final ZWaitPhase phase;
  final String name;

  const _OpponentCard({required this.phase, required this.name});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final found = phase == ZWaitPhase.found;
    final timeout = phase == ZWaitPhase.timeout;
    final displayName = name.trim().isEmpty ? 'حریف' : name;

    Widget disc;
    if (found) {
      disc = ChunkyBox(
        fill: z.coral,
        depth: 3,
        circle: true,
        width: 52,
        height: 52,
        child: Center(
          child: Text(
            avatarInitial(displayName, fallback: 'ح'),
            style: _t(23, FontWeight.w900, zs.onCoralSm, height: 1),
          ),
        ),
      );
    } else {
      disc = Opacity(
        opacity: timeout ? .6 : 1,
        child: CustomPaint(
          foregroundPainter: DashedBorderPainter(
            radius: 26,
            color: zs.chain,
            strokeWidth: ZGame.outline,
            dashWidth: 2 * ZGame.outline,
            dashGap: ZGame.outline,
            inset: ZGame.outline / 2,
            cssPhase: true,
          ),
          child: Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: z.surface, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Text(
              avatarInitial(displayName, fallback: 'ح'),
              style: _t(23, FontWeight.w900, z.ink60, height: 1),
            ),
          ),
        ),
      );
    }

    final chip = switch (phase) {
      ZWaitPhase.found => _Chip(
        text: 'آمد',
        fill: z.teal,
        ink: zs.onTealSm,
        outlined: true,
      ),
      ZWaitPhase.timeout => _Chip(text: 'نیومد', fill: z.surface, ink: z.ink60),
      ZWaitPhase.waiting => _Chip(
        text: 'در راه',
        fill: z.surface,
        ink: z.ink60,
        trailing: const _Dots(),
      ),
    };

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          disc,
          const SizedBox(height: 5),
          Text(
            displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _t(14.5, FontWeight.w900, z.ink),
          ),
          const SizedBox(height: 5),
          chip,
        ],
      ),
    );

    return MergeSemantics(
      child:
          found
              ? ChunkyBox(
                fill: z.surface,
                depth: 4,
                radius: 18,
                highlight: false,
                child: content,
              )
              : CustomPaint(
                foregroundPainter: DashedBorderPainter(
                  radius: 18,
                  color: zs.chain,
                  strokeWidth: ZGame.outline,
                  dashWidth: 2 * ZGame.outline,
                  dashGap: ZGame.outline,
                  inset: ZGame.outline / 2,
                  cssPhase: true,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: z.wash,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  // The 3 dp the solid card's border takes.
                  child: Padding(
                    padding: const EdgeInsets.all(ZGame.outline),
                    child: content,
                  ),
                ),
              ),
    );
  }
}

/// «آماده» / «در راه» / «آمد» / «نیومد»: a 22 dp pill; [outlined] draws the
/// 2.5 dp outline, otherwise the border is transparent (same box either way).
class _Chip extends StatelessWidget {
  final String text;
  final Color fill;
  final Color ink;
  final bool outlined;
  final Widget? leading;
  final Widget? trailing;

  const _Chip({
    required this.text,
    required this.fill,
    required this.ink,
    this.outlined = false,
    this.leading,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: outlined ? context.zs.outline : Colors.transparent,
          width: ZGame.outlineInner,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 4)],
          Text(text, style: _t(11, FontWeight.w900, ink, height: 1.2)),
          if (trailing != null) ...[const SizedBox(width: 5), trailing!],
        ],
      ),
    );
  }
}

/// The three bouncing dots after «در راه» (`dots`, 1.2 s, 200 ms apart).
class _Dots extends StatelessWidget {
  const _Dots();

  @override
  Widget build(BuildContext context) {
    final color = context.z.ink60;
    final animate = !homeReducedMotion(context);
    return HomeClock(
      enabled: animate,
      builder:
          (context, ms, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                _dot(color, animate ? _lift(ms, 200.0 * i) : null),
              ],
            ],
          ),
    );
  }

  /// 0 → 1 → 0 over the cycle; null (reduced motion) draws the base dot.
  static double _lift(double ms, double delay) => HomeLoop.keyframes(
    ms,
    1200,
    const [(0, 0), (.5, 1), (1, 0)],
    delayMs: delay.round(),
  );

  static Widget _dot(Color color, double? k) {
    final v = k ?? 1.0;
    final opacity = k == null ? 1.0 : .25 + .75 * v;
    return Transform.translate(
      offset: Offset(0, k == null ? 0 : -3 * v),
      child: Opacity(
        opacity: opacity,
        child: Container(
          width: 3.5,
          height: 3.5,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// The 3-link chain between the cards (76×28, canvas SVG): two solid links
/// beside the player, the third one dashed and blinking while the opponent is
/// on the way, a teal one snapping shut when they come, a dashed one drifting
/// away when they do not.
class _Chain extends StatelessWidget {
  final ZWaitPhase phase;

  const _Chain({required this.phase});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final animate = !homeReducedMotion(context);
    Widget paint(double blink, double pop) => CustomPaint(
      painter: _ChainPainter(
        phase: phase,
        surface: z.surface,
        wash: z.wash,
        teal: z.teal,
        outline: zs.outline,
        dash: zs.chain,
        blink: blink,
        pop: pop,
      ),
    );
    Widget chain = switch (phase) {
      ZWaitPhase.waiting when animate => HomeClock(
        enabled: true,
        builder: (context, ms, _) {
          // `live`: opacity 1 → .3 and back, 700 ms each way, linear.
          final k = (ms / 700) % 2;
          return paint(1 - .7 * (k <= 1 ? k : 2 - k), 1);
        },
      ),
      ZWaitPhase.found when animate => _PopChain(builder: paint),
      _ => paint(1, 1),
    };
    return ExcludeSemantics(child: chain);
  }
}

class _PopChain extends StatefulWidget {
  final Widget Function(double blink, double pop) builder;

  const _PopChain({required this.builder});

  @override
  State<_PopChain> createState() => _PopChainState();
}

class _PopChainState extends State<_PopChain>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder:
        (context, _) =>
            widget.builder(1, _PopInState.scaleAt(_controller.value)),
  );
}

class _ChainPainter extends CustomPainter {
  final ZWaitPhase phase;
  final Color surface;
  final Color wash;
  final Color teal;
  final Color outline;
  final Color dash;

  /// Opacity of the dashed link while it blinks; scale of the teal one.
  final double blink;
  final double pop;

  const _ChainPainter({
    required this.phase,
    required this.surface,
    required this.wash,
    required this.teal,
    required this.outline,
    required this.dash,
    required this.blink,
    required this.pop,
  });

  static RRect _link(double x) => RRect.fromRectAndRadius(
    Rect.fromLTWH(x, 3, 30, 18),
    const Radius.circular(9),
  );

  void _solid(Canvas canvas, double x, Color fill) {
    final r = _link(x);
    canvas.drawRRect(r, Paint()..color = fill);
    canvas.drawRRect(
      r,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  /// The SVG `<rect rx=9 stroke-dasharray="4 4">`: dashes start after the top
  /// left corner and run clockwise.
  void _dashed(Canvas canvas, double x) {
    final r = _link(x).outerRect;
    canvas.drawRRect(_link(x), Paint()..color = wash);
    final path =
        Path()
          ..moveTo(r.left + 9, r.top)
          ..lineTo(r.right - 9, r.top)
          ..arcToPoint(
            Offset(r.right - 9, r.bottom),
            radius: const Radius.circular(9),
          )
          ..lineTo(r.left + 9, r.bottom)
          ..arcToPoint(
            Offset(r.left + 9, r.top),
            radius: const Radius.circular(9),
          );
    final dashed = Path();
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 8) {
        dashed.addPath(
          m.extractPath(d, math.min(d + 4, m.length)),
          Offset.zero,
        );
      }
    }
    canvas.drawPath(
      dashed,
      Paint()
        ..color = dash
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    switch (phase) {
      case ZWaitPhase.waiting:
        _solid(canvas, 46, surface);
        _solid(canvas, 24, surface);
        final layer = Paint()..color = Color.fromRGBO(255, 255, 255, blink);
        canvas.saveLayer(const Rect.fromLTWH(-8, -4, 90, 36), layer);
        _dashed(canvas, 0);
        canvas.restore();
      case ZWaitPhase.found:
        _solid(canvas, 46, surface);
        _solid(canvas, 24, surface);
        canvas.save();
        canvas.translate(15, 12);
        canvas.scale(pop);
        canvas.translate(-15, -12);
        _solid(canvas, 0, teal);
        canvas.restore();
      case ZWaitPhase.timeout:
        _solid(canvas, 46, surface);
        _solid(canvas, 26, surface);
        canvas.save();
        canvas.translate(11, 12);
        canvas.rotate(-14 * math.pi / 180);
        canvas.translate(-11, -12);
        _dashed(canvas, -4);
        canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ChainPainter old) =>
      old.phase != phase ||
      old.blink != blink ||
      old.pop != pop ||
      old.surface != surface ||
      old.wash != wash ||
      old.teal != teal ||
      old.outline != outline ||
      old.dash != dash;
}

// ---------------------------------------------------------------------------
// Footer
// ---------------------------------------------------------------------------

class _Footer extends StatelessWidget {
  final ZWaitOpponentView view;

  const _Footer({required this.view});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final phase = view.phase;

    // `ChunkyPressable` reserves its solid edge in the layout, the canvas'
    // box-shadow does not: take it off the 12 gap and the 30 bottom space.
    const tealReserve = 5 + ZGame.outline;
    const neutralReserve = 4 + ZGame.outline;

    Widget teal({
      required String label,
      required Widget icon,
      VoidCallback? onTap,
      double size = 20,
    }) => ChunkyPressable(
      depth: 5,
      onTap: onTap,
      semanticLabel: label,
      builder:
          (context, depth, pressed) => ChunkyBox(
            fill: z.teal,
            deep: z.tealDeep,
            depth: depth,
            radius: 20,
            height: 58,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                icon,
                const SizedBox(width: 10),
                Text(
                  label,
                  maxLines: 1,
                  style: _t(
                    size,
                    FontWeight.w900,
                    z.onTeal,
                    height: 1,
                    shadows: [
                      Shadow(color: z.tealDeep, offset: const Offset(0, 2)),
                    ],
                  ),
                ),
              ],
            ),
          ),
    );

    Widget cancel() => ChunkyPressable(
      depth: 4,
      onTap: view.onCancel,
      semanticLabel: 'بی‌خیال',
      builder:
          (context, depth, pressed) => ChunkyBox(
            fill: z.surface,
            deep: zs.tileDeep,
            depth: depth,
            radius: 18,
            highlight: false,
            height: 54,
            child: Center(
              child: Text(
                'بی‌خیال',
                style: _t(17, FontWeight.w900, z.ink, height: 1),
              ),
            ),
          ),
    );

    final Widget first;
    Widget? second;
    switch (phase) {
      case ZWaitPhase.found:
        first = teal(
          label: 'شروع بازی',
          icon: ChunkyBox(
            fill: z.surface,
            depth: 0,
            circle: true,
            highlight: false,
            width: 34,
            height: 34,
            child: Center(
              child: SvgPicture.string(
                '<svg viewBox="0 0 20 22"><path d="M16 3L4 11l12 8z" '
                'fill="${svgHex(z.teal)}" stroke="${svgHex(zs.outline)}" '
                'stroke-width="2.6" stroke-linejoin="round"/></svg>',
                width: 14,
                height: 15,
              ),
            ),
          ),
          onTap: view.onStart,
        );
      case ZWaitPhase.timeout:
        if (view.canWaitMore) {
          first = teal(
            label: 'کمی دیگه صبر کن',
            size: 19,
            icon: _svg(
              '<circle cx="6" cy="6.5" r="4.5"/><path d="M6 4v2.6l1.6 1"/>',
              z.onTeal,
              size: 20,
              width: 2,
              viewBox: '0 0 12 12',
              joins: false,
            ),
            onTap: view.onWaitMore,
          );
          second = cancel();
        } else {
          first = cancel();
        }
      case ZWaitPhase.waiting:
        first = cancel();
    }

    final tealFirst =
        phase == ZWaitPhase.found ||
        (phase == ZWaitPhase.timeout && view.canWaitMore);
    final firstReserve = tealFirst ? tealReserve : neutralReserve;
    final lastReserve =
        second != null || !tealFirst ? neutralReserve : tealReserve;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 30 - lastReserve),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          first,
          if (second != null) ...[SizedBox(height: 12 - firstReserve), second],
        ],
      ),
    );
  }
}
