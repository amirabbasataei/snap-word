import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/view/widgets/z_game_hud.dart';
import 'package:wordchain/features/game/view/widgets/z_game_scaffold.dart';
import 'package:wordchain/features/game/view/widgets/z_game_shared.dart';
import 'package:wordchain/features/game/view/widgets/z_message_controller.dart';
import 'package:wordchain/features/game/view/widgets/z_persian_keyboard.dart';
import 'package:wordchain/features/game/view/widgets/z_taunt_tray.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_chain.dart';
import 'package:wordchain/features/party/view/widgets/party_choose_picker.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_rule_chips.dart';
import 'package:wordchain/features/party/view/widgets/party_seat.dart';
import 'package:wordchain/features/party/view/widgets/party_table.dart';
import 'package:wordchain/features/party/view/widgets/party_taunts.dart';


/// The game of a group room, driven only by [state]: header (leave, round,
/// turn clock), the active rules, the table and the word input with the game
/// keyboard. An eliminated player gets a spectator card instead of the input.
class PartyGameView extends StatefulWidget {
  final PartyTableState state;

  /// What is already in the word field (debug and goldens).
  final String initialDraft;
  final VoidCallback onLeave;
  final ValueChanged<String> onSubmit;

  /// The chooser tapped a seat.
  final ValueChanged<String> onChoose;
  final VoidCallback onTaunt;

  /// Whether the player may write messages of their own (a subscriber perk).
  final bool premium;

  /// Sends one; false when it could not go out, which keeps the text.
  final bool Function(String text) onMessage;

  /// How long a «انتخاب» pick lasts.
  final int chooseSeconds;

  const PartyGameView({
    super.key,
    required this.state,
    required this.onLeave,
    required this.onSubmit,
    required this.onChoose,
    required this.onTaunt,
    required this.premium,
    required this.onMessage,
    this.initialDraft = '',
    this.chooseSeconds = GameConstants.partyChooseSec,
  });

  @override
  State<PartyGameView> createState() => _PartyGameViewState();
}

class _PartyGameViewState extends State<PartyGameView> {
  late final _controller = TextEditingController(text: widget.initialDraft);
  final _focusNode = FocusNode();

  /// Message mode, as in a 1v1 match: the same input card and keyboard write a
  /// message, on anybody's turn (own controller, so a half-typed word is kept).
  final _message = ZMessageController();
  bool _messageMode = false;

  @override
  void didUpdateWidget(PartyGameView old) {
    super.didUpdateWidget(old);
    // My turn: the word is what matters now. The draft stays.
    if (!old.state.isMyTurn && widget.state.isMyTurn) _messageMode = false;
  }

  @override
  void dispose() {
    _controller.dispose();
    _message.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  bool get _canType => widget.state.isMyTurn && !widget.state.choosing;

  void _toggleMessage() {
    if (!widget.premium) {
      ZToast.show(context, zMessageLockedTitle, message: zMessageLockedBody);
      return;
    }
    setState(() => _messageMode = !_messageMode);
    if (!homeReducedMotion(context)) _focusNode.requestFocus();
  }

  void _submit() {
    if (_messageMode) {
      final text = _message.text.trim();
      if (text.isEmpty || !widget.onMessage(text)) return;
      _message.clear();
      setState(() => _messageMode = false);
      return;
    }
    final word = _controller.text.trim();
    if (word.isEmpty || !_canType) return;
    widget.onSubmit(word);
    _controller.clear();
    if (!homeReducedMotion(context)) _focusNode.requestFocus();
  }

  /// The letter the typed word ends with, to light the rule it would fire.
  String? _lastLetter(String draft) {
    final runes = draft.trim().runes.where((r) => r != 0x200C).toList();
    return runes.isEmpty ? null : String.fromCharCode(runes.last);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final short = MediaQuery.sizeOf(context).height < 700;
    return ZGameScaffold(
      header: _Header(state: state, onLeave: widget.onLeave),
      body: Column(
        children: [
          SizedBox(height: short ? 4 : 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder:
                  (context, value, _) => PartyRuleChips(
                    rules: state.rules,
                    litLetter: _canType ? _lastLetter(value.text) : null,
                    dense: short,
                  ),
            ),
          ),
          Expanded(child: _table(state)),
        ],
      ),
      footer:
          state.me.out && !_messageMode
              ? _spectator(context)
              : _input(context, state),
    );
  }

  Widget _table(PartyTableState state) {
    final flight = state.flight;
    final flightTo =
        flight == null
            ? null
            : state.players.indexWhere((p) => p.id == flight.toId);
    return PartyTable(
      seats: state.players.length,
      twoLines: state.mode == PartyMode.race,
      // Three words with an announcement under them; else three words (an
      // announcement then costs one while it shows). The same whatever is
      // happening, so seats never move.
      needs: PartyChain.needs,
      clockwise: state.clockwise,
      flight: state.mode == PartyMode.race ? flight : null,
      flightTo: flightTo,
      overlay:
          (layout) => PartyTauntLayer(
            layout: layout,
            players: state.players,
            taunts: state.taunts,
          ),
      seatBuilder: (i, spot, m) {
        final p = state.players[i];
        final selectable = state.canChoose(p.id);
        return PartySeat(
          key: ValueKey(p.id),
          player: p,
          order: i,
          spot: spot,
          metrics: m,
          isMe: i == 0,
          mode: state.mode,
          current: p.id == state.currentId && !p.out,
          secondsLeft: state.secondsLeft,
          turnSeconds: state.turnSeconds,
          skipped: p.id == state.skippedId,
          selectable: selectable,
          onTap: selectable ? () => widget.onChoose(p.id) : null,
          delta: state.deltas[p.id],
        );
      },
      centre:
          (size, tight) =>
              state.choosing
                  ? PartyChoosePicker(
                    secondsLeft: state.chooseSecondsLeft!,
                    tight: tight,
                    totalSeconds: widget.chooseSeconds,
                    chooserName:
                        state.isMyTurn
                            ? null
                            : state.player(state.currentId)?.name ?? '',
                  )
                  : PartyChain(
                    state: state,
                    height: size.height,
                    tight: tight,
                  ),
    );
  }

  Widget _input(BuildContext context, PartyTableState state) {
    final compact = MediaQuery.sizeOf(context).height < 700;
    final typing = _messageMode ? _message : _controller;
    final enabled = _messageMode || _canType;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(
                child: ZWordInput(
                  // A fresh field per mode: it binds its controller once.
                  key: ValueKey(_messageMode),
                  chunky: true,
                  customKeyboard: true,
                  controller: typing,
                  focusNode: _focusNode,
                  startLetter: _messageMode ? null : state.nextLetter,
                  enabled: enabled,
                  hintText:
                      _messageMode
                          ? zMessageHint
                          : state.isMyTurn && state.choosing
                          ? PartyCopy.chooseTitle
                          : null,
                  isOpponentThinking: !state.isMyTurn && !_messageMode,
                  opponentLabel: state.player(state.currentId)?.name ?? '',
                  onSubmit: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 8),
              ZChatButtons(
                premium: widget.premium,
                messageMode: _messageMode,
                onMessage: _toggleMessage,
                onTaunt: widget.onTaunt,
              ),
            ],
          ),
        ),
        SizedBox(height: compact ? 8 : 14),
        ZPersianKeyboard(
          controller: typing,
          enabled: enabled,
          spaceKey: _messageMode,
          onSend: _submit,
        ),
      ],
    );
  }

  Widget _spectator(BuildContext context) {
    final z = context.z;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        14,
        0,
        14,
        14 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ChunkyBox(
        fill: z.surface,
        depth: 5,
        radius: 22,
        highlight: false,
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              PartyCopy.spectating,
              textAlign: TextAlign.center,
              style: partyText(15, FontWeight.w900, z.ink, height: 1.6),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: PartyButton(
                    label: PartyCopy.taunt,
                    icon: (c) => PartyIcons.bubble(c, size: 20),
                    onTap: widget.onTaunt,
                  ),
                ),
                if (PlatformFeatures.typedMessages) ...[
                  const SizedBox(width: 10),
                  ZMessageButton(
                    premium: widget.premium,
                    active: false,
                    onTap: _toggleMessage,
                  ),
                ],
                const SizedBox(width: 10),
                Expanded(
                  child: PartyButton(
                    label: PartyCopy.leave,
                    accent: (fill: z.coral, deep: z.coralDeep, on: z.onCoral),
                    onTap: widget.onLeave,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final PartyTableState state;
  final VoidCallback onLeave;

  const _Header({required this.state, required this.onLeave});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Row(
        children: [
          ZGameBackButton(
            close: true,
            semanticLabel: PartyCopy.leaveRoom,
            onTap: onLeave,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Center(
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.2,
                child: ChunkyBox(
                  fill: z.surface,
                  depth: ZGame.depthMd - 1,
                  radius: 16,
                  highlight: false,
                  height: ZGame.gameScorePillHeight,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        PartyCopy.round(state.round),
                        style: partyText(
                          18,
                          FontWeight.w900,
                          z.ink,
                          height: 1.15,
                        ),
                      ),
                      Text(
                        PartyCopy.mode(state.mode),
                        style: partyText(11.5, FontWeight.w800, z.ink60),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          ZTimerRing(
            secondsRemaining: state.secondsLeft,
            totalSeconds: state.turnSeconds,
            calm: true,
          ),
        ],
      ),
    );
  }
}
