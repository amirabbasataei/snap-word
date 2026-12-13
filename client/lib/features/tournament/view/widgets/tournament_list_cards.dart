import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_copy.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// A section heading over the tab's cards.
class TournamentListTitle extends StatelessWidget {
  final String text;

  const TournamentListTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 4, bottom: 10),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: tournamentText(15, FontWeight.w900, context.z.ink, height: 1.3),
      ),
    ),
  );
}

/// What a player without an account sees first: what can be won and the way in.
class TournamentGuestCard extends StatelessWidget {
  /// The champion's prize of the next tournament, when there is one.
  final TournamentPrize? prize;
  final VoidCallback onJoin;

  const TournamentGuestCard({
    super.key,
    required this.prize,
    required this.onJoin,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final p = prize;
    return TournamentCard(
      radius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ChunkyBox(
                fill: z.amber,
                deep: z.amberDeep,
                depth: 4,
                radius: 13,
                width: 48,
                height: 48,
                alignment: Alignment.center,
                child: TournamentIcons.trophy(z.surface, zs.outline),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ثبت‌نام کن و جایزه ببر',
                      style: tournamentText(
                        16,
                        FontWeight.w900,
                        z.ink,
                        height: 1.4,
                      ),
                    ),
                    Text(
                      p == null
                          ? 'با یه نام کاربری می‌تونی توی تورنمنت‌ها بازی کنی.'
                          : 'قهرمان می‌بره: ${tournamentPrizeLabel(p)}',
                      style: tournamentText(
                        12.5,
                        FontWeight.w800,
                        z.ink60,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TournamentButton(
            fill: z.teal,
            deep: z.tealDeep,
            height: 50,
            onTap: onJoin,
            semanticLabel: 'ثبت‌نام',
            child: tournamentButtonLabel(
              'ثبت‌نام',
              18,
              z.onTeal,
              shadow: z.tealDeep,
            ),
          ),
        ],
      ),
    );
  }
}

/// One tournament of the tab: its name and standing, when and how big, its
/// champion once there is one, the prizes and the way to the details and the
/// bracket.
class TournamentListCard extends StatelessWidget {
  final TournamentSummary summary;
  final VoidCallback onOpen;

  /// Null before the draw: there is no bracket to show.
  final VoidCallback? onBracket;

  const TournamentListCard({
    super.key,
    required this.summary,
    required this.onOpen,
    required this.onBracket,
  });

  bool get _finished => summary.status == TournamentRegistrationStatus.finished;

  Widget _chip(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final live = summary.liveRound != null;
    final (text, fill, color) = switch (summary.status) {
      TournamentRegistrationStatus.finished => ('تموم شد', z.wash, z.ink),
      TournamentRegistrationStatus.closed when live => (
        'زنده',
        z.coral,
        zs.onCoralSm,
      ),
      TournamentRegistrationStatus.closed => ('ثبت‌نام بسته', z.wash, z.ink),
      TournamentRegistrationStatus.registered => (
        'ثبت‌نام شدی',
        z.teal,
        zs.onTealSm,
      ),
      TournamentRegistrationStatus.full => ('ظرفیت پر', z.coral, zs.onCoralSm),
      _ => ('ثبت‌نام باز', z.teal, zs.onTealSm),
    };
    return TournamentChip(
      text: text,
      fill: fill,
      color: color,
      height: 26,
      fontSize: 11.5,
      hPad: 10,
      border: 2,
      icon: live ? TournamentLiveDot(color: color) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final e = summary.edition;
    final champion = summary.champion;
    final seats =
        _finished
            ? '${toPersianDigits(e.capacity)} نفر'
            : '${toPersianDigits(summary.seated)} از ${toPersianDigits(e.capacity)} نفر';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      child: TournamentCard(
        radius: 22,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    e.title,
                    style: tournamentText(
                      17,
                      FontWeight.w900,
                      z.ink,
                      height: 1.35,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _chip(context),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${tournamentWhenLabel(e.startsAt)} · $seats',
              style: tournamentText(12, FontWeight.w700, z.ink60, height: 1.5),
            ),
            if (champion != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  TournamentDisc(
                    size: 36,
                    tint: champion.tint,
                    text: champion.initial,
                    fontSize: 15,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'قهرمان: ${champion.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tournamentText(
                        14.5,
                        FontWeight.w900,
                        z.ink,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: z.wash,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final p in e.prizes)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 78,
                            child: Text(
                              tournamentPrizeTitle(p.tier),
                              style: tournamentText(
                                12,
                                FontWeight.w900,
                                z.ink,
                                height: 1.5,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              tournamentPrizeLabel(p),
                              style: tournamentText(
                                12,
                                FontWeight.w700,
                                z.ink,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TournamentButton(
                    fill: z.indigo,
                    deep: z.indigoDeep,
                    height: 46,
                    radius: 16,
                    onTap: onOpen,
                    semanticLabel: 'جزئیات ${e.title}',
                    child: tournamentButtonLabel(
                      'جزئیات',
                      15,
                      z.onIndigo,
                      shadow: z.indigoDeep,
                    ),
                  ),
                ),
                if (onBracket != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: TournamentButton(
                      fill: z.surface,
                      deep: zs.tileDeep,
                      height: 46,
                      radius: 16,
                      highlight: false,
                      onTap: onBracket,
                      semanticLabel: 'جدول ${e.title}',
                      child: Text(
                        _finished ? 'جدول نهایی' : 'جدول',
                        style: tournamentText(15, FontWeight.w900, z.ink),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
