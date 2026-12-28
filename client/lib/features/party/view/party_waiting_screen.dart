import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_ribbon_title.dart';
import 'package:wordchain/features/game/view/widgets/z_game_hud.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_rule_chips.dart';
import 'package:wordchain/features/party/view/widgets/party_seat.dart';
import 'package:wordchain/features/party/view/widgets/party_table.dart';

/// A room before the game: the seats around the table (empty ones dashed), the
/// room's settings, the code of a private room and the host's controls.
class PartyWaitingView extends StatelessWidget {
  final PartyWaitingState state;

  /// Goes back and keeps the seat; [onLeave] gives it up.
  final VoidCallback onBack;
  final VoidCallback onLeave;
  final VoidCallback onShareCode;
  final VoidCallback onInvite;
  final VoidCallback onStart;

  /// Fills the free seats with bots; null when the server has none.
  final VoidCallback? onAddBots;
  final ValueChanged<String>? onRemoveBot;

  const PartyWaitingView({
    super.key,
    required this.state,
    required this.onBack,
    required this.onLeave,
    required this.onShareCode,
    required this.onInvite,
    required this.onStart,
    this.onAddBots,
    this.onRemoveBot,
  });

  @override
  Widget build(BuildContext context) {
    final settings = state.settings;
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground(calm: true)),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Row(
                    children: [
                      ZGameBackButton(
                        semanticLabel: PartyCopy.back,
                        onTap: onBack,
                      ),
                      const Expanded(
                        child: Center(
                          child: ZRibbonTitle(
                            PartyCopy.waitingTitle,
                            accent: ZDialogAccent.amber,
                            expand: false,
                          ),
                        ),
                      ),
                      ZGameBackButton(
                        close: true,
                        semanticLabel: PartyCopy.leaveRoom,
                        onTap: onLeave,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: _Summary(settings: settings, fee: state.feeNow),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: PartyRuleChips(rules: settings.rules),
                ),
                const SizedBox(height: 6),
                Expanded(child: _table(context)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: _footer(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _table(BuildContext context) => PartyTable(
    seats: state.settings.seats,
    twoLines: false,
    restOnBottom: false,
    needs: (_) => const [Size(144, 180), Size(130, 150)],
    seatBuilder: (i, spot, m) {
      if (i >= state.players.length) {
        return PartyEmptySeat(spot: spot, metrics: m);
      }
      final p = state.players[i];
      return PartySeat(
        key: ValueKey(p.id),
        player: p,
        order: i,
        spot: spot,
        metrics: m,
        isMe: i == 0,
        host: p.id == state.hostId,
        onRemove:
            p.bot && state.isHost && onRemoveBot != null
                ? () => onRemoveBot!(p.id)
                : null,
      );
    },
    centre: (_, _) => _centre(context),
  );

  Widget _centre(BuildContext context) {
    final z = context.z;
    final code = state.code;
    return ChunkyBox(
      fill: z.surface,
      depth: 5,
      radius: 22,
      highlight: false,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            code == null ? PartyCopy.publicRoom : PartyCopy.codeLabel,
            textAlign: TextAlign.center,
            style: partyText(13, FontWeight.w800, z.ink60),
          ),
          if (code != null) ...[
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                code,
                textDirection: TextDirection.ltr,
                style: partyText(
                  28,
                  FontWeight.w900,
                  z.ink,
                ).copyWith(letterSpacing: 3),
              ),
            ),
            const SizedBox(height: 4),
            PartyButton(
              label: PartyCopy.shareCode,
              icon: (c) => PartyIcons.share(c, size: 15),
              height: 38,
              fontSize: 13,
              onTap: onShareCode,
            ),
          ] else
            Text(
              PartyCopy.publicHint,
              textAlign: TextAlign.center,
              style: partyText(14, FontWeight.w900, z.ink, height: 1.6),
            ),
          const SizedBox(height: 4),
          Text(
            PartyCopy.seatsOf(state.players.length, state.settings.seats),
            textAlign: TextAlign.center,
            style: partyText(20, FontWeight.w900, z.ink),
          ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final z = context.z;
    final startsIn = state.startsIn;

    Widget caption(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ChunkyBox(
        fill: z.surface,
        depth: 0,
        radius: 14,
        highlight: false,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: partyText(13, FontWeight.w900, z.ink, height: 1.6),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (startsIn != null)
          caption(PartyCopy.startsIn(startsIn))
        else if (!state.isHost)
          caption(PartyCopy.waitingForHost)
        else if (!state.canStart)
          caption(PartyCopy.needPlayers)
        else if (state.settings.fee > 0 && state.feeNow == 0)
          caption(PartyCopy.aloneWithBots)
        else if (state.bots > 0 && onRemoveBot != null)
          caption(PartyCopy.botsHint),
        if (state.isHost && state.hasFreeSeat && onAddBots != null) ...[
          PartyButton(
            label: PartyCopy.addBots,
            icon: (c) => PartyIcons.robot(c),
            height: 46,
            onTap: onAddBots,
          ),
          const SizedBox(height: 6),
        ],
        if (state.isHost)
          Row(
            children: [
              Expanded(
                child: PartyButton(
                  label: PartyCopy.invite,
                  icon: (c) => PartyIcons.invite(c),
                  height: 54,
                  onTap: state.hasRoom ? onInvite : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PartyButton(
                  label: PartyCopy.start,
                  accent: (fill: z.teal, deep: z.tealDeep, on: z.onTeal),
                  height: 54,
                  fontSize: 19,
                  onTap: state.canStart ? onStart : null,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Mode · turn time · what it costs to start now.
class _Summary extends StatelessWidget {
  final PartySettings settings;
  final int fee;

  const _Summary({required this.settings, required this.fee});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    Widget pill(Widget icon, String text) => ChunkyBox(
      fill: z.surface,
      depth: 0,
      radius: 999,
      borderWidth: 2,
      highlight: false,
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 5),
          Text(text, style: partyText(12.5, FontWeight.w900, z.ink, height: 1)),
        ],
      ),
    );

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pill(
              PartyIcons.mode(settings.mode, z.ink, size: 14),
              PartyCopy.mode(settings.mode),
            ),
            const SizedBox(width: 6),
            pill(
              PartyIcons.clock(z.ink, size: 13),
              PartyCopy.seconds(settings.turnSeconds),
            ),
            const SizedBox(width: 6),
            PartyFeePill(fee: fee),
          ],
        ),
      ),
    );
  }
}
