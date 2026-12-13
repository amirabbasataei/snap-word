import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/dashed_tile.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_copy.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// «ثبت‌نامت انجام شد!» — the teal banner above the cards of a registered
/// player.
class TournamentRegisteredBanner extends StatelessWidget {
  final int drawMinutesBefore;

  const TournamentRegisteredBanner({
    super.key,
    required this.drawMinutesBefore,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final on = context.zs.onTealSm;
    return ChunkyBox(
      fill: z.teal,
      deep: z.tealDeep,
      depth: 4,
      radius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          ChunkyBox(
            fill: z.surface,
            circle: true,
            depth: 0,
            highlight: false,
            width: 36,
            height: 36,
            alignment: Alignment.center,
            child: TournamentIcons.check(context.zs.tealInk),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'ثبت‌نامت انجام شد!',
                  style: tournamentText(15, FontWeight.w900, on, height: 1.3),
                ),
                Text(
                  'قرعه‌کشی ${toPersianDigits(drawMinutesBefore)} دقیقه قبل از شروع انجام می‌شود',
                  style: tournamentText(12, FontWeight.w800, on, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The tournament's name card: title, format line, start time, the mini bracket,
/// and under it either the countdown to the start or the «live» line.
class TournamentIntroCard extends StatelessWidget {
  final TournamentRegistration registration;
  final TournamentNow now;

  const TournamentIntroCard({
    super.key,
    required this.registration,
    required this.now,
  });

  String _clockChip() => switch (registration.status) {
    TournamentRegistrationStatus.full => 'ظرفیت پر',
    TournamentRegistrationStatus.registered => 'ثبت‌نام شدی',
    TournamentRegistrationStatus.closed => 'ثبت‌نام بسته شد',
    _ => 'ثبت‌نام باز است',
  };

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final e = registration.edition;
    final closed = registration.status == TournamentRegistrationStatus.closed;
    final champion = registration.champion;
    final live = registration.liveRound;
    // Seats closed but the night has not begun: keep counting down to it.
    final counting = !closed || (live == null && e.startsAt.isAfter(now()));
    return TournamentCard(
      radius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      style: tournamentText(
                        21,
                        FontWeight.w900,
                        z.ink,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      '${toPersianDigits(e.capacity)} نفر · ${toPersianDigits(e.roundCount)} دور · فقط یک شب',
                      style: tournamentText(
                        12.5,
                        FontWeight.w700,
                        z.ink60,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 7),
                    TournamentChip(
                      text: tournamentWhenLabel(e.startsAt),
                      fill: z.wash,
                      color: z.ink,
                      height: 24,
                      fontSize: 11.5,
                      icon: TournamentIcons.clock(z.ink),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // The canvas puts this SVG inline in a block, which leaves a
              // 9 dp descender gap under it: the row is 85.1 dp tall and the
              // text column is centred in it.
              SizedBox(
                height: 85.1,
                child: Align(
                  alignment: AlignmentDirectional.topCenter,
                  child: Transform.translate(
                    offset: const Offset(0, -2),
                    child: TournamentIcons.miniBracket(
                      outline: zs.outline,
                      indigo: z.indigo,
                      coral: z.coral,
                      teal: z.teal,
                      amber: z.amber,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: z.wash, width: 2)),
            ),
            child:
                registration.status == TournamentRegistrationStatus.finished
                    ? _ChampionRow(champion: champion)
                    : closed && !counting
                    ? Row(
                      children: [
                        if (live != null) ...[
                          TournamentChip(
                            text: 'زنده',
                            fill: z.coral,
                            color: zs.onCoralSm,
                            height: 24,
                            fontSize: 12,
                            hPad: 10,
                            border: 2.5,
                            icon: TournamentLiveDot(color: zs.onCoralSm),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            live == null
                                ? 'دور بعد به‌زودی شروع می‌شه'
                                : 'تورنمنت شروع شده · ${tournamentRoundLong(live)} در جریان است',
                            style: tournamentText(
                              13,
                              FontWeight.w800,
                              z.ink,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    )
                    : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'تا شروع تورنمنت',
                                style: tournamentText(
                                  14.5,
                                  FontWeight.w900,
                                  z.ink,
                                ),
                              ),
                            ),
                            TournamentChip(
                              text: _clockChip(),
                              fill: z.surface,
                              color: z.ink,
                              border: 2,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TournamentCountdownTiles(target: e.startsAt, now: now),
                      ],
                    ),
          ),
        ],
      ),
    );
  }
}

/// Three indigo tiles counting down to [target]: ثانیه on the right, ساعت on
/// the left (the Row is RTL, so the first child sits at the right). The
/// seconds tile gives a small beat every second.
class TournamentCountdownTiles extends StatelessWidget {
  final DateTime target;
  final TournamentNow now;

  const TournamentCountdownTiles({
    super.key,
    required this.target,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    return TournamentTicker(
      now: now,
      builder: (context, t) {
        var s = target.difference(t).inSeconds;
        if (s < 0) s = 0;
        final animate = !homeReducedMotion(context);
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            HomeClock(
              enabled: animate,
              builder:
                  (context, ms, child) => Transform.scale(
                    scale: HomeLoop.keyframes(ms, 1000, const [
                      (0, 1),
                      (.15, 1.12),
                      (.35, 1),
                      (1, 1),
                    ]),
                    child: child,
                  ),
              child: _tile(context, s % 60, 'ثانیه'),
            ),
            const SizedBox(width: 10),
            _tile(context, s % 3600 ~/ 60, 'دقیقه'),
            const SizedBox(width: 10),
            _tile(context, s ~/ 3600, 'ساعت'),
          ],
        );
      },
    );
  }

  Widget _tile(BuildContext context, int value, String label) {
    final z = context.z;
    return ChunkyBox(
      fill: z.indigo,
      deep: z.indigoDeep,
      depth: 4,
      radius: 18,
      highlight: false,
      width: 84,
      height: 70,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            toPersianDigits(value.toString().padLeft(2, '0')),
            style: tournamentText(
              32,
              FontWeight.w900,
              z.onIndigo,
              height: 1,
              tabular: true,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: tournamentText(12, FontWeight.w800, z.onIndigo, height: 1),
          ),
        ],
      ),
    );
  }
}

/// «ظرفیت» — who is in and a one-line note: a disc per seat up to
/// [_maxDiscs] players, a filling bar for a bigger draw.
class TournamentSeatsCard extends StatelessWidget {
  final TournamentRegistration registration;

  const TournamentSeatsCard({super.key, required this.registration});

  static const _perRow = 8;
  static const _maxDiscs = 32;

  String _note() {
    final r = registration;
    final free = toPersianDigits(r.free);
    return switch (r.status) {
      TournamentRegistrationStatus.registered =>
        'شمارهٔ تو ${toPersianDigits(r.mySeat ?? 0)} است · $free جای خالی مانده',
      TournamentRegistrationStatus.full =>
        'اگر کسی انصراف بدهد، نفر اول لیست انتظار وارد می‌شود',
      TournamentRegistrationStatus.closed =>
        'تورنمنت با ${toPersianDigits(r.edition.capacity)} نفر شروع شد',
      TournamentRegistrationStatus.finished =>
        'تورنمنت با ${toPersianDigits(r.edition.capacity)} نفر برگزار شد',
      _ => '$free جای خالی مانده · با پر شدن ظرفیت ثبت‌نام بسته می‌شود',
    };
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final r = registration;
    final cap = r.edition.capacity;
    final full =
        r.status == TournamentRegistrationStatus.full ||
        r.status == TournamentRegistrationStatus.closed ||
        r.status == TournamentRegistrationStatus.finished;
    final bySeat = {for (final s in r.seats) s.number: s};
    final rows = (cap + _perRow - 1) ~/ _perRow;
    return TournamentCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'ظرفیت',
                  style: tournamentText(16, FontWeight.w900, z.ink),
                ),
              ),
              TournamentChip(
                text:
                    full
                        ? 'تکمیل · ${toPersianDigits(cap)} از ${toPersianDigits(cap)}'
                        : '${toPersianDigits(r.filled)} از ${toPersianDigits(cap)} نفر',
                fill: full ? z.coral : z.surface,
                color: full ? context.zs.onCoralSm : z.ink,
                height: 24,
                fontSize: 11.5,
                hPad: 10,
                border: 2,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (cap > _maxDiscs)
            _FillBar(filled: full ? cap : r.filled, capacity: cap)
          else
            for (var row = 0; row < rows; row++) ...[
              if (row > 0) const SizedBox(height: 8),
              Row(
                children: [
                  for (var col = 0; col < _perRow; col++) ...[
                    if (col > 0) const SizedBox(width: 6),
                    Expanded(
                      child: Center(
                        child: _Seat(
                          number: row * _perRow + col + 1,
                          exists: row * _perRow + col < cap,
                          seat: bySeat[row * _perRow + col + 1],
                          mine: r.mySeat == row * _perRow + col + 1,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          const SizedBox(height: 12),
          Row(
            children: [
              TournamentIcons.info(z.ink60, size: 15),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _note(),
                  style: tournamentText(
                    12,
                    FontWeight.w700,
                    z.ink60,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Seat extends StatelessWidget {
  final int number;
  final TournamentSeat? seat;
  final bool mine;

  /// False past the capacity: the cell of a short last row stays empty.
  final bool exists;

  const _Seat({
    required this.number,
    required this.seat,
    required this.mine,
    this.exists = true,
  });

  static const size = 33.0;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = seat;
    if (!exists) return const SizedBox(width: size, height: size);
    if (s == null) {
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
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Text(
              toPersianDigits(number),
              style: tournamentText(11.5, FontWeight.w800, z.ink60, height: 1),
            ),
          ),
        ),
      );
    }
    return TournamentDisc(
      size: size,
      tint: s.tint,
      text: s.initial,
      fontSize: 14,
      border: 2.5,
      ring: mine ? z.coral : null,
      ringSpread: 5.5,
      shadows: [if (mine) BoxShadow(color: z.surface, spreadRadius: 3)],
    );
  }
}

/// How full a big draw is: the seats are too many to draw one by one.
class _FillBar extends StatelessWidget {
  final int filled;
  final int capacity;

  const _FillBar({required this.filled, required this.capacity});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      key: const ValueKey('tournament-capacity-bar'),
      height: 22,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: z.wash,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: context.zs.outline, width: 2.5),
      ),
      alignment: AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: capacity == 0 ? 0 : (filled / capacity).clamp(0.0, 1.0),
        heightFactor: 1,
        child: ColoredBox(color: z.teal),
      ),
    );
  }
}

/// The finished tournament's winner.
class _ChampionRow extends StatelessWidget {
  final TournamentPlayer? champion;

  const _ChampionRow({required this.champion});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final p = champion;
    return Row(
      children: [
        if (p != null) ...[
          TournamentDisc(size: 36, tint: p.tint, text: p.initial, fontSize: 15),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(
            p == null ? 'تورنمنت تموم شد' : 'قهرمان: ${p.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tournamentText(15, FontWeight.w900, z.ink, height: 1.4),
          ),
        ),
      ],
    );
  }
}
