import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/avatar_initial.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_coin.dart';
import 'package:wordchain/core/widgets/z_disc_avatar.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/core/widgets/z_stroked_text.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

/// The result of a group game: the podium of places 1–3 with their payouts,
/// everyone else in a list, «گزارش کلمهٔ غلط», «دوباره» and «خروج».
class PartyOverView extends StatelessWidget {
  final PartyResult result;
  final VoidCallback onAgain;
  final VoidCallback onExit;

  /// Flags a word of the game; null (nothing was played) hides the button.
  final VoidCallback? onReport;

  const PartyOverView({
    super.key,
    required this.result,
    required this.onAgain,
    required this.onExit,
    this.onReport,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final mine = result.mine;
    // Place 0 is a player who left: out of the ranking, not above first.
    final happy = mine.place == 1 || mine.place == 2;
    final rest = result.placings.where((p) => !_onPodium(p)).toList();
    final short = MediaQuery.sizeOf(context).height < 700;

    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground(calm: true)),
          SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Column(
                      children: [
                        Semantics(
                          header: true,
                          child: ZStrokedText(
                            PartyCopy.resultTitle(mine.place),
                            fontSize: short ? 34 : 42,
                            fill: switch (mine.place) {
                              1 => z.amber,
                              2 => z.teal,
                              _ => z.surface,
                            },
                            stroke: 6,
                          ),
                        ),
                        if (mine.payout > 0)
                          _WonPill(coins: mine.payout),
                        SizedBox(height: short ? 4 : 12),
                        ExcludeSemantics(
                          child: ZMascot(
                            mood:
                                happy ? ZMascotMood.happy : ZMascotMood.sad,
                            size: short ? 76 : 112,
                          ),
                        ),
                        SizedBox(height: short ? 6 : 14),
                        _Podium(result: result),
                        const SizedBox(height: 14),
                        for (final p in rest) ...[
                          _Row(
                            placing: p,
                            mode: result.mode,
                            mine: p.player.id == result.myId,
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                ),
                if (onReport != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: PartyButton(
                      label: PartyCopy.reportWord,
                      accent: (
                        fill: z.coral,
                        deep: z.coralDeep,
                        on: z.onCoral,
                      ),
                      icon: (c) => PartyIcons.flag(c, size: 22),
                      height: 56,
                      fontSize: 20,
                      onTap: onReport,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: PartyButton(
                          label: PartyCopy.again,
                          caption:
                              result.fee > 0
                                  ? PartyCopy.againFee(result.fee)
                                  : null,
                          accent: (
                            fill: z.teal,
                            deep: z.tealDeep,
                            on: z.onTeal,
                          ),
                          height: 56,
                          fontSize: 19,
                          onTap: onAgain,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: PartyButton(
                          label: PartyCopy.leave,
                          height: 56,
                          onTap: onExit,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

bool _onPodium(PartyPlacing p) => p.place >= 1 && p.place <= 3;

class _WonPill extends StatelessWidget {
  final int coins;

  const _WonPill({required this.coins});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ChunkyBox(
      fill: z.surface,
      depth: 3,
      radius: 999,
      highlight: false,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ZCoin(size: 18),
          const SizedBox(width: 6),
          Text(
            PartyCopy.won(coins),
            style: partyText(15, FontWeight.w900, z.ink, height: 1.5),
          ),
        ],
      ),
    );
  }
}

class _Podium extends StatelessWidget {
  final PartyResult result;

  const _Podium({required this.result});

  @override
  Widget build(BuildContext context) {
    final top = result.placings.where(_onPodium).toList();
    Widget cell(int index, {required int flex}) => Expanded(
      flex: flex,
      child:
          index < top.length
              ? _Pedestal(
                placing: top[index],
                mode: result.mode,
                mine: top[index].player.id == result.myId,
              )
              : const SizedBox(),
    );
    // 2nd at the start, 1st in the middle, 3rd at the end.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        cell(1, flex: 10),
        const SizedBox(width: 6),
        cell(0, flex: 11),
        const SizedBox(width: 6),
        cell(2, flex: 10),
      ],
    );
  }
}

class _Pedestal extends StatelessWidget {
  final PartyPlacing placing;
  final PartyMode mode;
  final bool mine;

  const _Pedestal({
    required this.placing,
    required this.mode,
    required this.mine,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final place = placing.place;
    final first = place == 1;
    final player = placing.player;
    final name = mine ? PartyCopy.you : player.name;
    final (blockFill, onBlock) = switch (place) {
      1 => (z.amber, z.onAmber),
      2 => (z.indigo, z.onIndigo),
      _ => (z.surface, z.ink),
    };
    final (discFill, onDisc) =
        mine
            ? (z.indigo, z.onIndigo)
            : player.bot
            ? (z.amber, z.onAmber)
            : switch (place) {
              1 => (z.coral, zs.onCoralSm),
              2 => (z.teal, z.onTeal),
              _ => (z.amber, z.onAmber),
            };
    final left = mode == PartyMode.race ? PartyCopy.left(player.count) : null;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: Semantics(
        container: true,
        excludeSemantics: true,
        label: [
          PartyCopy.place(place),
          name,
          if (left != null) left,
          if (placing.payout > 0) PartyCopy.won(placing.payout),
        ].join('، '),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (first)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: PartyIcons.crown(z.amber, zs.outline, width: 38),
              ),
            ZDiscAvatar(
              fill: discFill,
              onFill: onDisc,
              letter:
                  player.bot ? null : avatarInitial(player.name, fallback: '؟'),
              size: first ? 62 : 52,
              avatarId: player.avatarId,
            ),
            const SizedBox(height: 6),
            ChunkyBox(
              fill: blockFill,
              depth: 4,
              highlight: place != 3,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(14),
                bottom: Radius.circular(4),
              ),
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: switch (place) {
                    1 => 108,
                    2 => 88,
                    _ => 72,
                  },
                  minWidth: double.infinity,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      toPersianDigits(place),
                      style: partyText(
                        first ? 34 : 26,
                        FontWeight.w900,
                        onBlock,
                        height: 1.15,
                      ),
                    ),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: partyText(14, FontWeight.w900, onBlock),
                    ),
                    if (left != null)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          left,
                          style: partyText(11, FontWeight.w800, onBlock),
                        ),
                      ),
                    if (placing.payout > 0) ...[
                      const SizedBox(height: 3),
                      PartyFeePill(fee: placing.payout),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 4th and below.
class _Row extends StatelessWidget {
  final PartyPlacing placing;
  final PartyMode mode;
  final bool mine;

  const _Row({required this.placing, required this.mode, required this.mine});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final player = placing.player;
    return MergeSemantics(
      child: ChunkyBox(
        fill: mine ? z.tintIndigo : z.surface,
        depth: 3,
        radius: 16,
        highlight: false,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Text(
                placing.place == 0 ? '–' : toPersianDigits(placing.place),
                semanticsLabel: placing.place == 0 ? PartyCopy.leftGame : null,
                style: partyText(16, FontWeight.w900, z.ink),
              ),
            ),
            ExcludeSemantics(
              child: ZDiscAvatar(
                fill:
                    mine
                        ? z.indigo
                        : player.bot
                        ? z.amber
                        : z.wash,
                onFill: mine ? z.onIndigo : z.ink,
                letter:
                    player.bot
                        ? null
                        : avatarInitial(player.name, fallback: '؟'),
                size: 34,
                highlight: false,
                avatarId: player.avatarId,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                mine ? PartyCopy.you : player.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: partyText(14.5, FontWeight.w900, z.ink),
              ),
            ),
            if (mode == PartyMode.race)
              Text(
                PartyCopy.left(player.count),
                style: partyText(12.5, FontWeight.w800, z.ink60),
              ),
          ],
        ),
      ),
    );
  }
}
