import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_copy.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// «برنامه‌ی شب» — the four rounds as four small cards.
class TournamentScheduleCard extends StatelessWidget {
  final TournamentEdition edition;

  const TournamentScheduleCard({super.key, required this.edition});

  static const _tints = [
    TournamentTint.indigo,
    TournamentTint.teal,
    TournamentTint.amber,
    TournamentTint.coral,
  ];

  static const _perRow = 4;

  /// Four round cards from [first]; a short row after the first keeps the
  /// cards' width.
  Widget _row(int first) {
    final total = edition.rounds.length;
    final cells = first == 0 && total < _perRow ? total : _perRow;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = first; i < first + cells; i++) ...[
            if (i > first) const SizedBox(width: 6),
            Expanded(
              child:
                  i < total
                      ? _RoundTile(
                        index: i,
                        round: edition.rounds[i],
                        tint: _tints[i % _tints.length],
                      )
                      : const SizedBox.shrink(),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return TournamentCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'برنامه‌ی شب',
                  style: tournamentText(16, FontWeight.w900, z.ink),
                ),
              ),
              TournamentChip(
                text: 'هر دور ${toPersianDigits(edition.roundMinutes)} دقیقه',
                fill: z.wash,
                color: z.ink,
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var row = 0; row * _perRow < edition.rounds.length; row++) ...[
            if (row > 0) const SizedBox(height: 8),
            _row(row * _perRow),
          ],
        ],
      ),
    );
  }
}

class _RoundTile extends StatelessWidget {
  final int index;
  final TournamentRoundInfo round;
  final TournamentTint tint;

  const _RoundTile({
    required this.index,
    required this.round,
    required this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 7),
      decoration: BoxDecoration(
        color: z.wash,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.zs.outline, width: 2.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TournamentDisc(
            size: 26,
            tint: tint,
            text: toPersianDigits(index + 1),
            fontSize: 13,
          ),
          const SizedBox(height: 5),
          Text(
            tournamentRoundShort(round.size),
            maxLines: 1,
            style: tournamentText(11.5, FontWeight.w900, z.ink, height: 1.2),
          ),
          const SizedBox(height: 5),
          Text(
            tournamentClockLabel(round.startsAt),
            style: tournamentText(
              13,
              FontWeight.w900,
              z.ink,
              height: 1.1,
              tabular: true,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '${toPersianDigits(round.matchCount)} بازی',
            style: tournamentText(10.5, FontWeight.w700, z.ink60, height: 1.1),
          ),
        ],
      ),
    );
  }
}

/// «جایزه‌ها» — what each finish wins.
class TournamentPrizesCard extends StatelessWidget {
  final TournamentEdition edition;

  const TournamentPrizesCard({super.key, required this.edition});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return TournamentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'جایزه‌ها',
                  style: tournamentText(16, FontWeight.w900, z.ink),
                ),
              ),
              if (edition.freeEntry)
                TournamentChip(
                  text: 'بدون ورودی · رایگان',
                  fill: z.teal,
                  color: context.zs.onTealSm,
                  border: 2,
                ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < edition.prizes.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _PrizeRow(prize: edition.prizes[i]),
          ],
        ],
      ),
    );
  }
}

class _PrizeRow extends StatelessWidget {
  final TournamentPrize prize;

  const _PrizeRow({required this.prize});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final semi = prize.tier == TournamentPrizeTier.semiFinalist;
    final Widget icon = switch (prize.tier) {
      TournamentPrizeTier.champion => TournamentIcons.bolt(
        z.surface,
        zs.outline,
      ),
      TournamentPrizeTier.finalist => const _CoinPair(),
      TournamentPrizeTier.semiFinalist => TournamentIcons.shieldStar(
        z.surface,
        zs.outline,
        z.amber,
      ),
    };
    return Row(
      children: [
        ChunkyBox(
          fill: semi ? z.indigo : z.amber,
          deep: semi ? z.indigoDeep : z.amberDeep,
          depth: 4,
          radius: 13,
          width: 44,
          height: 44,
          alignment: Alignment.center,
          child: icon,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tournamentPrizeTitle(prize.tier),
                style: tournamentText(14, FontWeight.w900, z.ink, height: 1.3),
              ),
              Text(
                tournamentPrizeLabel(prize),
                style: tournamentText(
                  12,
                  FontWeight.w700,
                  z.ink60,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Two overlapping amber coins (the finalist's prize icon).
class _CoinPair extends StatelessWidget {
  const _CoinPair();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    Widget coin() => TournamentCoin(size: 22, fill: z.amber, ring: z.amberDeep);
    // Two 22 dp coins overlapping by 7.
    return SizedBox(
      width: 37,
      height: 22,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          PositionedDirectional(start: 0, top: 0, child: coin()),
          PositionedDirectional(start: 15, top: 0, child: coin()),
        ],
      ),
    );
  }
}

/// An outlined amber coin with an inner ring.
class TournamentCoin extends StatelessWidget {
  final double size;
  final Color fill;
  final Color ring;

  const TournamentCoin({
    super.key,
    required this.size,
    required this.fill,
    required this.ring,
  });

  @override
  Widget build(BuildContext context) {
    return ChunkyBox(
      fill: fill,
      circle: true,
      depth: 0,
      width: size,
      height: size,
      borderWidth: 2.5,
      alignment: Alignment.center,
      child: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: ring, width: 2.2),
        ),
      ),
    );
  }
}

/// The four rule cards under the prizes; the last one carries the reminder
/// switch.
class TournamentRulesList extends StatelessWidget {
  final TournamentEdition edition;
  final bool reminderOn;
  final ValueChanged<bool> onReminder;

  const TournamentRulesList({
    super.key,
    required this.edition,
    required this.reminderOn,
    required this.onReminder,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Rule(
          tint: TournamentTint.indigo,
          icon: TournamentIcons.people(z.onIndigo),
          title: 'هر بازی یک رویارویی ۱ به ۱',
          body: 'برنده به دور بعد می‌رود، بازنده حذف می‌شود',
        ),
        const SizedBox(height: 12),
        _Rule(
          tint: TournamentTint.amber,
          icon: TournamentIcons.hourglass(z.onAmber),
          title: 'سر وقت حاضر باش',
          body:
              'اگر ${toPersianDigits(edition.noShowMinutes)} دقیقه بعد از شروع دور نیایی، بازی را باخته‌ای',
        ),
        const SizedBox(height: 12),
        _Rule(
          tint: TournamentTint.coral,
          icon: TournamentIcons.bell(zs.onCoralSm),
          title: 'یادآوری شروع دور',
          body:
              '${toPersianDigits(edition.reminderMinutesBefore)} دقیقه قبل از بازی‌ات خبرت می‌کنیم',
          trailing: _Switch(on: reminderOn, onChanged: onReminder),
        ),
      ],
    );
  }
}

class _Rule extends StatelessWidget {
  final TournamentTint tint;
  final Widget icon;
  final String title;
  final String body;
  final Widget? trailing;

  const _Rule({
    required this.tint,
    required this.icon,
    required this.title,
    required this.body,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final (fill, deep, _) = context.tournamentTint(tint);
    return ChunkyBox(
      fill: z.surface,
      depth: 4,
      radius: 18,
      highlight: false,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          ChunkyBox(
            fill: fill,
            deep: deep,
            depth: 3,
            radius: 13,
            width: 40,
            height: 40,
            alignment: Alignment.center,
            child: icon,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: tournamentText(
                    14.5,
                    FontWeight.w900,
                    z.ink,
                    height: 1.3,
                  ),
                ),
                Text(
                  body,
                  style: tournamentText(
                    12,
                    FontWeight.w700,
                    z.ink60,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

/// The 54×32 reminder switch: teal when on, `muted` when off.
class _Switch extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onChanged;

  const _Switch({required this.on, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    return Semantics(
      toggled: on,
      label: 'یادآوری شروع دور',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(!on),
        child: Container(
          width: 54,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          alignment:
              on
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
          decoration: BoxDecoration(
            color: on ? z.teal : zs.muted,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: zs.outline, width: 3),
          ),
          child: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: z.surface,
              shape: BoxShape.circle,
              border: Border.all(color: zs.outline, width: 2.5),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the registration page's bottom bar does with a tap.
class TournamentRegistrationActions {
  final VoidCallback onRegister;
  final VoidCallback onCancel;
  final VoidCallback onWaitingList;
  final VoidCallback onOpenBracket;
  final VoidCallback onVerifyPhone;

  const TournamentRegistrationActions({
    required this.onRegister,
    required this.onCancel,
    required this.onWaitingList,
    required this.onOpenBracket,
    required this.onVerifyPhone,
  });
}

/// The bar under the cards: a one-line note and the state's button(s).
class TournamentRegistrationBar extends StatelessWidget {
  final TournamentRegistration registration;
  final TournamentRegistrationActions actions;

  const TournamentRegistrationBar({
    super.key,
    required this.registration,
    required this.actions,
  });

  Widget _bracketButton(BuildContext context, String label) {
    final z = context.z;
    return TournamentButton(
      fill: z.indigo,
      deep: z.indigoDeep,
      height: 56,
      onTap: actions.onOpenBracket,
      semanticLabel: label,
      child: tournamentButtonLabel(label, 19, z.onIndigo, shadow: z.indigoDeep),
    );
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final r = registration;

    Widget note({Widget? icon, Widget? dot, required String text}) => Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (dot != null) dot,
        if (icon != null) icon,
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: tournamentText(12.5, FontWeight.w800, z.ink60, height: 1.3),
          ),
        ),
      ],
    );

    final List<Widget> children = switch (r.status) {
      TournamentRegistrationStatus.open => [
        note(
          dot: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: z.coral, shape: BoxShape.circle),
          ),
          text: 'فقط ${toPersianDigits(r.free)} جای خالی مانده · ورود رایگان',
        ),
        TournamentButton(
          fill: z.teal,
          deep: z.tealDeep,
          height: 58,
          onTap: actions.onRegister,
          semanticLabel: 'ثبت‌نام در تورنمنت',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChunkyBox(
                fill: z.surface,
                circle: true,
                depth: 0,
                highlight: false,
                width: 34,
                height: 34,
                alignment: Alignment.center,
                child: TournamentIcons.chevronStart(z.teal),
              ),
              const SizedBox(width: 10),
              tournamentButtonLabel(
                'ثبت‌نام در تورنمنت',
                21,
                z.onTeal,
                shadow: z.tealDeep,
              ),
            ],
          ),
        ),
      ],
      TournamentRegistrationStatus.registered => [
        Row(
          children: [
            Expanded(
              flex: 10,
              child: TournamentButton(
                fill: z.indigo,
                deep: z.indigoDeep,
                onTap: actions.onOpenBracket,
                semanticLabel: 'جدول تورنمنت',
                child: tournamentButtonLabel(
                  'جدول تورنمنت',
                  18,
                  z.onIndigo,
                  shadow: z.indigoDeep,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 7,
              child: TournamentButton(
                fill: z.surface,
                deep: zs.tileDeep,
                depth: 4,
                radius: 18,
                highlight: false,
                onTap: actions.onCancel,
                semanticLabel: 'لغو ثبت‌نام',
                child: Text(
                  'لغو ثبت‌نام',
                  maxLines: 1,
                  style: tournamentText(15, FontWeight.w900, z.ink),
                ),
              ),
            ),
          ],
        ),
      ],
      // Not drawn on the canvas: once on the list the join button gives way
      // to a note and a way out (same chunky surface button as «لغو ثبت‌نام»).
      TournamentRegistrationStatus.full when r.onWaitingList => [
        note(
          icon: TournamentIcons.hourglass(z.ink60, size: 15),
          text:
              'توی لیست انتظاری · ${toPersianDigits(r.waitingCount)} نفر در لیست انتظارند',
        ),
        TournamentButton(
          fill: z.surface,
          deep: zs.tileDeep,
          depth: 4,
          radius: 18,
          highlight: false,
          height: 56,
          onTap: actions.onCancel,
          semanticLabel: 'خروج از لیست انتظار',
          child: Text(
            'خروج از لیست انتظار',
            maxLines: 1,
            style: tournamentText(16, FontWeight.w900, z.ink),
          ),
        ),
      ],
      TournamentRegistrationStatus.full => [
        note(
          icon: TournamentIcons.people(z.ink60, size: 15),
          text:
              'ظرفیت تکمیل شد · ${toPersianDigits(r.waitingCount)} نفر در لیست انتظارند',
        ),
        TournamentButton(
          fill: z.amber,
          deep: z.amberDeep,
          height: 56,
          onTap: actions.onWaitingList,
          semanticLabel: 'ورود به لیست انتظار',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TournamentIcons.hourglass(z.onAmber, size: 22),
              const SizedBox(width: 10),
              tournamentButtonLabel('ورود به لیست انتظار', 19, z.onAmber),
            ],
          ),
        ),
      ],
      TournamentRegistrationStatus.closed => [
        note(icon: TournamentIcons.lock(z.ink60), text: 'ثبت‌نام بسته شد'),
        _bracketButton(
          context,
          r.liveRound == null ? 'دیدن جدول' : 'تماشای جدول زنده',
        ),
      ],
      TournamentRegistrationStatus.finished => [
        _bracketButton(context, 'دیدن جدول نهایی'),
      ],
      // Prizes go to the verified phone number, and Eitaa lets no mini app ask
      // for one: there the tournament can only be watched.
      TournamentRegistrationStatus.needsVerification
          when !PlatformFeatures.ownSignIn =>
        [
          note(
            icon: TournamentIcons.phone(z.ink60),
            text:
                'ثبت‌نام تورنمنت شمارهٔ تأییدشده می‌خواد و فعلاً از اینجا نمی‌شه',
          ),
        ],
      TournamentRegistrationStatus.needsVerification => [
        note(
          icon: TournamentIcons.phone(z.ink60),
          text: 'برای شرکت در تورنمنت شماره‌ی موبایلت باید تأیید شده باشد',
        ),
        TournamentButton(
          fill: z.coral,
          deep: z.coralDeep,
          height: 56,
          onTap: actions.onVerifyPhone,
          semanticLabel: 'تأیید شماره‌ی موبایل',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TournamentIcons.phone(z.onCoral, size: 22),
              const SizedBox(width: 10),
              tournamentButtonLabel(
                'تأیید شماره‌ی موبایل',
                19,
                z.onCoral,
                shadow: z.coralDeep,
              ),
            ],
          ),
        ),
      ],
    };

    return TournamentBottomBar(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            children[i],
          ],
        ],
      ),
    );
  }
}
