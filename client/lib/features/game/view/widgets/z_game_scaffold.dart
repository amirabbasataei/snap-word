import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/view/widgets/z_exit_confirm.dart';
import 'package:wordchain/features/game/view/widgets/z_game_hud.dart';
import 'package:wordchain/features/game/view/widgets/z_game_shared.dart';
import 'package:wordchain/features/game/view/widgets/z_persian_keyboard.dart';
import 'package:wordchain/features/game/view/widgets/z_taunt_tray.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';

/// Frame of the "A · mascot-led" active-game screens: the calm sky scene
/// behind a [header], the [body] filling the middle and the [footer] (see
/// [ZGameFooter]) at the bottom. Typing uses the game's own keyboard, which
/// the footer draws flush with the bottom edge (it pads for the gesture bar
/// itself), so the scaffold never reacts to the system keyboard.
class ZGameScaffold extends StatelessWidget {
  final Widget header;
  final Widget body;
  final Widget footer;

  const ZGameScaffold({
    super.key,
    required this.header,
    required this.body,
    required this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.zs.sky3,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground(calm: true)),
          SafeArea(
            bottom: false,
            child: Column(children: [header, Expanded(child: body), footer]),
          ),
        ],
      ),
    );
  }
}

/// Top of the active-game screens: the back button (ends the game after a
/// confirmation), the [center] widget (score pill) and the timer [ring] on one
/// row, then [below] (chips) 12dp lower.
class ZGameHeader extends StatelessWidget {
  final Widget center;
  final Widget ring;

  /// Chips under the row; null leaves the header one row tall.
  final Widget? below;

  const ZGameHeader({
    super.key,
    required this.center,
    required this.ring,
    this.below,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      child: Column(
        children: [
          Row(
            children: [
              ZGameBackButton(onTap: () => zShowEndGameDialog(context)),
              const SizedBox(width: 10),
              Expanded(child: center),
              const SizedBox(width: 10),
              ring,
            ],
          ),
          if (below != null) ...[const SizedBox(height: 12), below!],
        ],
      ),
    );
  }
}

/// The input card (with an optional [banner] above it), the chunky power-up
/// row and the [ZPersianKeyboard] under them. [opponentLabel] set → the card shows «… در حال فکر کردن…»
/// while it is the opponent's turn; [longWordMinLength] set → the
/// double-score tag appears for long words. [powerups] picks the tiles;
/// [trailing] sits beside the input card (the
/// taunt button of ZVersus); [thinkingAccessory] stands at the end of the
/// «… در حال فکر کردن» card.
class ZGameFooter extends StatefulWidget {
  final GameActive state;
  final Widget? banner;
  final String? opponentLabel;
  final int? longWordMinLength;
  final List<String> powerups;
  final Widget? trailing;
  final Widget? thinkingAccessory;

  /// Non-null (1v1 only) shows the taunt and message buttons beside the input
  /// card; the value says whether this player may type messages (a
  /// subscriber perk). Taunts are free for everyone.
  final bool? chatPremium;

  /// False blocks typing even on the player's turn (an overlay is up).
  final bool inputEnabled;

  const ZGameFooter({
    super.key,
    required this.state,
    this.banner,
    this.opponentLabel,
    this.longWordMinLength,
    this.powerups = const ['hint', 'extra_time', 'shield'],
    this.trailing,
    this.thinkingAccessory,
    this.chatPremium,
    this.inputEnabled = true,
  });

  @override
  State<ZGameFooter> createState() => _ZGameFooterState();
}

class _ZGameFooterState extends State<ZGameFooter> {
  /// Shared by the word field and the keyboard that types into it.
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  /// 1v1 message mode: the same input card and keyboard type a free-text
  /// message (own controller, so a half-typed word is kept) and the send key
  /// sends it. Works on either turn, which is the point: the clock only runs
  /// for the player whose turn it is.
  final _messageController = TextEditingController();
  bool _messageMode = false;

  bool get _canType => widget.state.isMyTurn && widget.inputEnabled;
  bool get _typingAllowed => _messageMode || _canType;
  TextEditingController get _activeController =>
      _messageMode ? _messageController : _controller;

  @override
  void initState() {
    super.initState();
    _messageController.addListener(_capMessage);
  }

  /// The keyboard edits the controller directly, so the cap is applied here
  /// (the server cuts at the same length).
  void _capMessage() {
    final runes = _messageController.text.runes.toList();
    if (runes.length <= GameConstants.customMessageMaxRunes) return;
    final cut = String.fromCharCodes(
      runes.take(GameConstants.customMessageMaxRunes),
    );
    _messageController.value = TextEditingValue(
      text: cut,
      selection: TextSelection.collapsed(offset: cut.length),
    );
  }

  @override
  void didUpdateWidget(ZGameFooter oldWidget) {
    super.didUpdateWidget(oldWidget);
    // When my turn starts the word field is what matters: leave message mode
    // (the draft stays in the message controller).
    if (_messageMode &&
        !oldWidget.state.isMyTurn &&
        widget.state.isMyTurn) {
      _messageMode = false;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _messageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _toggleMessage() {
    if (widget.chatPremium != true) {
      ZToast.show(
        context,
        zMessageLockedTitle,
        message: zMessageLockedBody,
      );
      return;
    }
    setState(() => _messageMode = !_messageMode);
    if (!homeReducedMotion(context)) _focusNode.requestFocus();
  }

  void _sendMessage(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return;
    context.read<GameBloc>().add(MessageSent(text));
    _messageController.clear();
    setState(() => _messageMode = false);
  }

  void _submit() {
    if (_messageMode) {
      _sendMessage(_messageController.text);
      return;
    }
    final word = _controller.text.trim();
    if (word.isEmpty || !_canType) return;
    context.read<GameBloc>().add(WordSubmitted(word));
    _controller.clear();
    if (!homeReducedMotion(context)) _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final compact = MediaQuery.sizeOf(context).height < 600;
    final thinking = widget.opponentLabel != null && !state.isMyTurn;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.banner != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: widget.banner,
                ),
              Row(
                children: [
                  Expanded(
                    child: ZWordInput(
                      // A fresh field per mode: it binds its controller once.
                      key: ValueKey(_messageMode),
                      chunky: true,
                      customKeyboard: true,
                      controller: _activeController,
                      focusNode: _focusNode,
                      startLetter: _messageMode ? null : state.nextStartLetter,
                      linkPosition: state.linkPosition,
                      enabled: _typingAllowed,
                      hintText: _messageMode ? 'پیام خودت رو بنویس…' : null,
                      hintWord: _messageMode ? null : state.hintWord,
                      isOpponentThinking: thinking && !_messageMode,
                      opponentLabel: widget.opponentLabel ?? 'حریف',
                      longWordMinLength:
                          _messageMode ? null : widget.longWordMinLength,
                      thinkingAccessory: widget.thinkingAccessory,
                      onSubmit:
                          (word) =>
                              _messageMode
                                  ? _sendMessage(word)
                                  : context.read<GameBloc>().add(
                                    WordSubmitted(word),
                                  ),
                    ),
                  ),
                  if (widget.chatPremium != null) ...[
                    const SizedBox(width: 8),
                    ZChatButtons(
                      premium: widget.chatPremium!,
                      messageMode: _messageMode,
                      onMessage: _toggleMessage,
                    ),
                  ],
                  if (widget.trailing != null) ...[
                    const SizedBox(width: 8),
                    widget.trailing!,
                  ],
                ],
              ),
              SizedBox(height: compact ? 8 : 14),
              ZPowerupBar(state: state, types: widget.powerups, chunky: true),
              SizedBox(height: compact ? 8 : 12),
            ],
          ),
        ),
        ZPersianKeyboard(
          controller: _activeController,
          enabled: _typingAllowed,
          onSend: _submit,
        ),
      ],
    );
  }
}
