import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_copy.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// Said to the champion once the coins are in: the main prize comes later.
const tournamentMainPrizeSoon = 'جایزهٔ اصلی هم به‌زودی بهت تعلق می‌گیره';

/// What a bracket page says about the night and about the signed-in player,
/// derived from the [TournamentBracket] at one moment: the status card's lines,
/// the strip over the button and the button itself.
class TournamentBracketCopy {
  final String statusTitle;
  final String statusSub;
  final String stripTitle;
  final String stripSub;

  /// Players in the strip's avatars: the player (or the champion) and, while
  /// a duel is ahead, the opponent.
  final TournamentPlayer? stripMe;
  final bool stripMeOut;
  final TournamentPlayer? stripOpponent;
  final TournamentBracketAction action;
  final String actionLabel;

  const TournamentBracketCopy({
    required this.statusTitle,
    required this.statusSub,
    required this.stripTitle,
    required this.stripSub,
    required this.stripMe,
    required this.stripMeOut,
    required this.stripOpponent,
    required this.action,
    required this.actionLabel,
  });

  /// The player is not in the draw (watching).
  bool get spectator => action == TournamentBracketAction.none;

  factory TournamentBracketCopy.of(TournamentBracket b) {
    final stage = b.stage;
    final live = b.live;
    final rounds = b.rounds;
    final finished = b.finished;
    final inDraw = b.myIndexIn(0) >= 0;
    final me = inDraw ? b.player(b.myId) : null;

    // Status card.
    String title;
    String sub;
    if (finished) {
      final champ = b.player(b.championId!);
      title = 'تورنمنت تمام شد';
      sub = 'قهرمان: ${champ.id == b.myId ? 'تو!' : champ.name}';
    } else {
      final r = rounds[stage];
      final left = r.matches.length * 2;
      if (live) {
        title = '${tournamentRoundLong(r.size)} · زنده';
        sub =
            '${r.matches.length == 1 ? 'یک' : toPersianDigits(r.matches.length)} بازی در جریان · ${toPersianDigits(left)} بازیکن';
      } else {
        title =
            stage == 0
                ? 'قرعه‌کشی انجام شد'
                : 'دور ${toPersianDigits(stage)} تمام شد';
        sub =
            '${stage == 0 ? '${toPersianDigits(left)} بازیکن' : '${toPersianDigits(left)} نفر ماندند'} · ${tournamentRoundShort(r.size)} ساعت ${tournamentClockLabel(r.startsAt)}';
      }
    }

    if (me == null) {
      return TournamentBracketCopy(
        statusTitle: title,
        statusSub: sub,
        stripTitle: '',
        stripSub: '',
        stripMe: null,
        stripMeOut: false,
        stripOpponent: null,
        action: TournamentBracketAction.none,
        actionLabel: '',
      );
    }

    // The strip and the button.
    String stripTitle;
    String stripSub;
    TournamentPlayer? stripMe = me;
    var out = false;
    TournamentPlayer? opp;
    TournamentBracketAction action;
    String label = '';
    final exit = b.myExitRound;
    if (finished) {
      final champ = b.player(b.championId!);
      if (champ.id == b.myId) {
        // The button credits the coins only; the main prize (whatever it is)
        // is handed over by an admin, so the copy never says it has arrived.
        final coins = b.championPrize?.coins ?? 0;
        stripTitle = 'تو قهرمان شدی!';
        if (b.prizeClaimed) {
          stripSub = tournamentMainPrizeSoon;
          action = TournamentBracketAction.claimed;
          label = 'سکه‌ها رو گرفتی';
        } else {
          stripSub =
              b.championPrize == null
                  ? ''
                  : 'جایزه: ${tournamentPrizeLabel(b.championPrize!)}';
          action = TournamentBracketAction.claim;
          label =
              coins > 0
                  ? 'دریافت ${formatPersianNumber(coins)} سکه'
                  : 'دریافت جایزه';
        }
      } else {
        stripTitle = 'قهرمان: ${champ.name}';
        stripSub =
            exit == null
                ? ''
                : 'تو در ${tournamentRoundLong(rounds[exit].size)} حذف شدی';
        stripMe = champ;
        action = TournamentBracketAction.home;
        label = 'بازگشت به خانه';
      }
    } else if (exit != null) {
      final k = exit;
      final i = b.myIndexIn(k);
      final m = rounds[k].matches[i >> 1];
      final rival = b.player(b.column(k)[i ^ 1]!);
      final mine = (i & 1) == 0 ? m.scoreA : m.scoreB;
      final theirs = (i & 1) == 0 ? m.scoreB : m.scoreA;
      stripTitle = 'در ${tournamentRoundLong(rounds[k].size)} حذف شدی';
      stripSub =
          mine == null || theirs == null
              ? 'به ${rival.name} باختی'
              : 'به ${rival.name} باختی · ${toPersianDigits(mine)} – ${toPersianDigits(theirs)}';
      out = true;
      final cur = rounds[stage];
      action = TournamentBracketAction.watch;
      label =
          live
              ? 'تماشای زنده‌ی ${tournamentRoundLong(cur.size)}'
              : 'یادآوری ${tournamentRoundLong(cur.size)}';
    } else {
      final cur = rounds[stage];
      final i = b.myIndexIn(stage);
      opp = b.player(b.column(stage)[i ^ 1]!);
      stripTitle = 'حریف تو: ${opp.name}';
      stripSub =
          '${tournamentRoundLong(cur.size)}${live ? ' · الان بازی کن' : ' · ساعت ${tournamentClockLabel(cur.startsAt)}'}';
      if (live) {
        action = TournamentBracketAction.start;
      } else {
        action = TournamentBracketAction.wait;
        label = 'بازی ساعت ${tournamentClockLabel(cur.startsAt)} شروع می‌شود';
      }
    }

    return TournamentBracketCopy(
      statusTitle: title,
      statusSub: sub,
      stripTitle: stripTitle,
      stripSub: stripSub,
      stripMe: stripMe,
      stripMeOut: out,
      stripOpponent: opp,
      action: action,
      actionLabel: label,
    );
  }
}

/// What the bracket page's button does.
enum TournamentBracketAction {
  /// The player is only watching: no strip, no button.
  none,

  /// «شروع بازی» — the duel is open.
  start,

  /// Muted «بازی ساعت … شروع می‌شود».
  wait,

  /// «تماشای زنده‌ی …» / «یادآوری …» for a player who is out.
  watch,

  /// «دریافت جایزه».
  claim,

  /// The cup's prize was already taken.
  claimed,

  /// «بازگشت به خانه».
  home,
}

/// The card under the header: round icon, what is going on, and its clock.
class TournamentStatusCard extends StatelessWidget {
  final TournamentBracket bracket;
  final TournamentBracketCopy copy;
  final TournamentNow now;

  const TournamentStatusCard({
    super.key,
    required this.bracket,
    required this.copy,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final stage = bracket.stage;
    final finished = bracket.finished;
    final live = bracket.live;
    final fill = finished ? z.amber : (live ? z.coral : z.indigo);
    final on = finished ? z.onAmber : (live ? zs.onCoralSm : z.onIndigo);
    return ChunkyBox(
      fill: z.surface,
      depth: 4,
      radius: 20,
      highlight: false,
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          ChunkyBox(
            fill: fill,
            depth: 3,
            radius: 14,
            width: 42,
            height: 42,
            alignment: Alignment.center,
            child: Text(
              finished
                  ? 'ق'
                  : toPersianDigits(
                    (stage + 1).clamp(1, bracket.rounds.length),
                  ),
              style: tournamentText(17, FontWeight.w900, on, height: 1),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy.statusTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tournamentText(
                    15.5,
                    FontWeight.w900,
                    z.ink,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  copy.statusSub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tournamentText(
                    11.5,
                    FontWeight.w700,
                    z.ink60,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 11),
          if (finished)
            TournamentChip(
              text: 'پایان',
              fill: z.wash,
              color: z.ink,
              height: 26,
              fontSize: 12,
              hPad: 10,
            )
          else
            TournamentTicker(
              now: now,
              builder: (context, t) {
                final round = bracket.currentRound!;
                if (live) {
                  return _Clock(
                    pill: TournamentChip(
                      text: 'زنده',
                      fill: z.coral,
                      color: zs.onCoralSm,
                      height: 26,
                      fontSize: 12,
                      hPad: 10,
                      border: 2.5,
                      icon: TournamentLiveDot(color: zs.onCoralSm),
                    ),
                    label:
                        '${tournamentMsLabel(round.endsAt.difference(t))} مانده',
                  );
                }
                return _Clock(
                  pill: Container(
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: z.inkSurface,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TournamentIcons.clock(z.onInkSurface),
                        const SizedBox(width: 5),
                        Text(
                          tournamentHmsLabel(round.startsAt.difference(t)),
                          style: tournamentText(
                            12.5,
                            FontWeight.w900,
                            z.onInkSurface,
                            height: 1,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  label: 'تا شروع',
                );
              },
            ),
        ],
      ),
    );
  }
}

class _Clock extends StatelessWidget {
  final Widget pill;
  final String label;

  const _Clock({required this.pill, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        pill,
        const SizedBox(height: 3),
        Text(
          label,
          style: tournamentText(
            10,
            FontWeight.w800,
            context.z.ink60,
            height: 1,
            tabular: true,
          ),
        ),
      ],
    );
  }
}

/// The dark strip over the button: the player's duel, their exit, or the cup.
class TournamentMatchStrip extends StatelessWidget {
  final TournamentBracketCopy copy;

  const TournamentMatchStrip({super.key, required this.copy});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ChunkyBox(
      fill: z.inkSurface,
      deep: z.indigo,
      depth: 4,
      radius: 18,
      highlight: false,
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          SizedBox(
            width: 62,
            height: 36,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (copy.stripMe != null)
                  PositionedDirectional(
                    start: 0,
                    top: 0,
                    child: _stripDisc(
                      context,
                      copy.stripMe!,
                      out: copy.stripMeOut,
                    ),
                  ),
                if (copy.stripOpponent != null)
                  PositionedDirectional(
                    start: 26,
                    top: 0,
                    child: _stripDisc(context, copy.stripOpponent!),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy.stripTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tournamentText(
                    14.5,
                    FontWeight.w900,
                    z.onInkSurface,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 2),
                Opacity(
                  opacity: .78,
                  child: Text(
                    copy.stripSub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tournamentText(
                      11.5,
                      FontWeight.w700,
                      z.onInkSurface,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stripDisc(
    BuildContext context,
    TournamentPlayer p, {
    bool out = false,
  }) {
    final z = context.z;
    final (fill, _, on) = context.tournamentTint(p.tint);
    Widget d = Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: Border.all(color: z.onInkSurface, width: 2.5),
      ),
      child: Text(
        p.initial,
        style: tournamentText(15, FontWeight.w900, on, height: 1),
      ),
    );
    if (out) {
      d = Opacity(
        opacity: .45,
        child: ColorFiltered(colorFilter: TournamentDisc.grayscale, child: d),
      );
    }
    return d;
  }
}

/// The bar under the tree: the strip and the page's button.
class TournamentBracketBar extends StatelessWidget {
  final TournamentBracketCopy copy;
  final VoidCallback onStart;
  final VoidCallback onWatch;
  final VoidCallback onClaim;
  final VoidCallback onHome;

  const TournamentBracketBar({
    super.key,
    required this.copy,
    required this.onStart,
    required this.onWatch,
    required this.onClaim,
    required this.onHome,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final Widget button = switch (copy.action) {
      TournamentBracketAction.start => TournamentButton(
        fill: z.teal,
        deep: z.tealDeep,
        onTap: onStart,
        semanticLabel: 'شروع بازی',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ChunkyBox(
              fill: z.surface,
              circle: true,
              depth: 0,
              highlight: false,
              width: 32,
              height: 32,
              alignment: Alignment.center,
              child: TournamentIcons.play(z.teal, zs.outline),
            ),
            const SizedBox(width: 10),
            tournamentButtonLabel(
              'شروع بازی',
              21,
              z.onTeal,
              shadow: z.tealDeep,
            ),
          ],
        ),
      ),
      TournamentBracketAction.wait || TournamentBracketAction.claimed => _Muted(
        label: copy.actionLabel,
        icon: copy.action == TournamentBracketAction.wait,
      ),
      TournamentBracketAction.watch ||
      TournamentBracketAction.home => TournamentButton(
        fill: z.indigo,
        deep: z.indigoDeep,
        onTap: copy.action == TournamentBracketAction.home ? onHome : onWatch,
        semanticLabel: copy.actionLabel,
        child: tournamentButtonLabel(
          copy.actionLabel,
          19,
          z.onIndigo,
          shadow: z.indigoDeep,
        ),
      ),
      TournamentBracketAction.claim => TournamentButton(
        fill: z.amber,
        deep: z.amberDeep,
        onTap: onClaim,
        semanticLabel: copy.actionLabel,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TournamentIcons.trophy(z.surface, zs.outline),
            const SizedBox(width: 10),
            tournamentButtonLabel(copy.actionLabel, 21, z.onAmber),
          ],
        ),
      ),
      TournamentBracketAction.none => const SizedBox.shrink(),
    };
    return TournamentBottomBar(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TournamentMatchStrip(copy: copy),
          const SizedBox(height: 10),
          button,
        ],
      ),
    );
  }
}

/// The disabled button: `muted` fill, outlined, no edge.
class _Muted extends StatelessWidget {
  final String label;
  final bool icon;

  const _Muted({required this.label, required this.icon});

  @override
  Widget build(BuildContext context) {
    final zs = context.zs;
    return ChunkyBox(
      fill: zs.muted,
      depth: 0,
      radius: 20,
      highlight: false,
      height: 54,
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon) ...[
            TournamentIcons.clock(zs.mutedInk, size: 15),
            const SizedBox(width: 8),
          ],
          Text(
            label,
            maxLines: 1,
            style: tournamentText(
              16.5,
              FontWeight.w900,
              zs.mutedInk,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}
