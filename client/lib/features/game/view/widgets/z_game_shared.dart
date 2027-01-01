import 'package:flutter/material.dart';
import 'package:wordchain/core/widgets/z_icon.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pill.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/features/game/view/widgets/z_game_power.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/theme/app_elevation.dart';
import 'package:wordchain/core/theme/app_spacing.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/dashed_tile.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/services/ad_service.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/data/game_repository.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/data/link_position.dart';

/// Shared pieces of the ZSolo/ZPlay/ZVersus game screens — header back
/// button, timer row, powerup tile atom, dashed "next word" tile, and the
/// restyled word-input bar.

/// Back/close button — 34×34 rounded square, `ink60` arrow on `paper`.
class ZBackButton extends StatelessWidget {
  final VoidCallback onTap;

  const ZBackButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: z.paper,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: z.line),
        ),
        child: Icon(Icons.arrow_back, size: 16, color: z.ink60),
      ),
    );
  }
}

/// Numeric countdown + track bar — the turn-timer row atop ZSolo/ZPlay.
class ZTimerRow extends StatelessWidget {
  final int secondsRemaining;
  final int totalSeconds;

  const ZTimerRow({
    super.key,
    required this.secondsRemaining,
    required this.totalSeconds,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final fraction =
        totalSeconds <= 0
            ? 0.0
            : (secondsRemaining / totalSeconds).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(top: ZSpacing.md),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text(
              toPersianDigits(secondsRemaining.toString().padLeft(2, '0')),
              style: ZTypography.cardTitle.copyWith(
                color: z.coral,
                fontSize: 15,
              ),
            ),
          ),
          const SizedBox(width: ZSpacing.sm),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(ZRadius.chip),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 8,
                backgroundColor: z.wash,
                valueColor: AlwaysStoppedAnimation(z.coral),
              ),
            ),
          ),
          const SizedBox(width: ZSpacing.sm),
          Text('ثانیه', style: ZTypography.metaLabel.copyWith(color: z.ink40)),
        ],
      ),
    );
  }
}

/// The hint power-up's glyph — a small indigo badge (matches the canvas's
/// nested `<span>` exactly; the bare "؟" text alone is invisible against
/// the tile's `paper` background since `onIndigo` is white/near-white).
class ZHintIcon extends StatelessWidget {
  const ZHintIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      width: 24,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: z.indigo,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '؟',
        style: TextStyle(
          color: z.onIndigo,
          fontWeight: FontWeight.w900,
          fontSize: 14,
        ),
      ),
    );
  }
}

/// A single power-up slot: icon glyph, top-leading badge count, label below.
class ZPowerupTile extends StatelessWidget {
  final Widget icon;
  final int count;
  final String label;
  final bool enabled;
  final VoidCallback? onTap;
  final String? priceLabel; // coin cost, shown when no inventory is owned
  final bool dimmed; // looks unavailable (can't afford) but stays tappable

  const ZPowerupTile({
    super.key,
    required this.icon,
    required this.count,
    required this.label,
    required this.enabled,
    this.onTap,
    this.priceLabel,
    this.dimmed = false,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Expanded(
      child: Column(
        children: [
          GestureDetector(
            onTap: enabled ? onTap : null,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: double.infinity,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: z.paper,
                    borderRadius: BorderRadius.circular(ZRadius.tileMax),
                    border: Border.all(color: z.line),
                    boxShadow:
                        enabled
                            ? ZElevation.solidEdge(
                              z.line,
                              depth: ZElevation.cardDepth,
                            )
                            : null,
                  ),
                  child: Opacity(
                    opacity: enabled && !dimmed ? 1 : 0.4,
                    child: icon,
                  ),
                ),
                if (count > 0)
                  PositionedDirectional(
                    top: -5,
                    start: -3,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: z.ink,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        toPersianDigits(count),
                        style: TextStyle(
                          color: z.paper,
                          fontWeight: FontWeight.w800,
                          fontSize: 9.5,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            textAlign: TextAlign.center,
            style: ZTypography.metaLabel.copyWith(
              color: z.ink60,
              fontSize: 10.5,
            ),
          ),
          if (priceLabel != null)
            Text(
              priceLabel!,
              textAlign: TextAlign.center,
              style: ZTypography.metaLabel.copyWith(
                color: z.ink40,
                fontSize: 9.5,
              ),
            ),
        ],
      ),
    );
  }
}

/// The power-up row shared by ZSolo/ZPlay/ZVersus: one [ZPowerupTile] per entry
/// in [types] (`hint`, `extra_time`, `shield`), wired to the bloc.
/// Count = owned inventory; when empty a use costs coins (price shown). Guests
/// see their free-hint allowance, and tapping anything else raises the upsell.
class ZPowerupBar extends StatelessWidget {
  final GameActive state;
  final List<String> types;

  /// Opt-in "A · mascot-led" look (chunky tiles). Default = legacy tiles, so
  /// ZPlay / ZVersus are unchanged until they are restyled.
  final bool chunky;

  const ZPowerupBar({
    super.key,
    required this.state,
    required this.types,
    this.chunky = false,
  });

  static const _labels = {
    'hint': 'راهنما',
    'extra_time': 'وقت بیشتر',
    'shield': 'سپر',
  };

  Widget _icon(BuildContext context, String type) {
    final z = context.z;
    switch (type) {
      case 'hint':
        return ZIcon('lightbulb', size: 22, color: z.indigo);
      case 'extra_time':
        return ZIcon('timer-reset', size: 22, color: z.amber);
      default:
        return ZIcon('shield', size: 22, color: z.coral);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Authenticated players' live balance decides whether a tile looks affordable.
    return BlocBuilder<AuthCubit, AuthState>(
      bloc: getIt<AuthCubit>(),
      builder: (context, auth) {
        final coins = auth is AuthAuthenticated ? auth.coins : 0;
        final isGuest = state.guestHintUsesLeft != 999;
        return Row(
          children: [
            for (var i = 0; i < types.length; i++) ...[
              if (i > 0) const SizedBox(width: ZSpacing.sm),
              _tile(context, types[i], isGuest, coins),
            ],
          ],
        );
      },
    );
  }

  Widget _tile(BuildContext context, String type, bool isGuest, int coins) {
    final cost = GameConstants.powerupCostCoins[type]!;
    final owned =
        isGuest
            ? (type == 'hint' ? state.guestHintUsesLeft : 0)
            : (state.powerupCounts[type] ?? 0);
    final cantAfford = !isGuest && owned == 0 && coins < cost;

    var enabled = GameBloc.canUsePowerup(state, type);
    if (isGuest && type == 'hint' && state.guestHintUsesLeft <= 0) {
      enabled = false;
    }
    // Multiplayer can't wait on an ad, so there an unaffordable tile is just off;
    // solo / vs-AI keep it tappable to offer the rewarded ad.
    if (cantAfford && state.isMultiplayer) enabled = false;

    void onTap() {
      if (cantAfford) {
        _showNeedCoinsSheet(context, type, cost - coins);
      } else {
        context.read<GameBloc>().add(PowerupRequested(type));
      }
    }

    if (chunky) {
      return ZChunkyPowerupTile(
        type: type,
        count: owned,
        label: _labels[type]!,
        enabled: enabled,
        dimmed: cantAfford,
        priceLabel:
            !isGuest && owned == 0 ? '${toPersianDigits(cost)} سکه' : null,
        onTap: onTap,
      );
    }

    return ZPowerupTile(
      icon: _icon(context, type),
      count: owned,
      label: _labels[type]!,
      enabled: enabled,
      dimmed: cantAfford,
      priceLabel:
          !isGuest && owned == 0 ? '${toPersianDigits(cost)} سکه' : null,
      onTap: onTap,
    );
  }

  Future<void> _showNeedCoinsSheet(
    BuildContext context,
    String type,
    int missing,
  ) async {
    final bloc = context.read<GameBloc>();
    // The clocks stop while the sheet (and any ad) is up; solo/vs-AI only.
    bloc.add(const GamePaused());
    await showZDialog<void>(
      context,
      builder:
          (_) =>
              _NeedCoinsSheet(powerupLabel: _labels[type]!, missing: missing),
    );
    bloc.add(const GameResumed());
  }
}

/// "Not enough coins" sheet with the rewarded-ad top-up.
class _NeedCoinsSheet extends StatefulWidget {
  final String powerupLabel;
  final int missing;

  const _NeedCoinsSheet({required this.powerupLabel, required this.missing});

  @override
  State<_NeedCoinsSheet> createState() => _NeedCoinsSheetState();
}

class _NeedCoinsSheetState extends State<_NeedCoinsSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _watchAd() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final watched = await getIt<AdService>().showRewardedAd();
      if (!watched) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = 'الان تبلیغی نیست، بعداً دوباره امتحان کن';
          });
        }
        return;
      }
      final coins = await getIt<GameRepository>().claimRewardedAd();
      await getIt<AuthCubit>().setCoins(coins);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'وصل نشد، دوباره امتحان کن';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final title = 'سکهٔ کافی برای «${widget.powerupLabel}» نداری';
    return ZDialogCard(
      semanticLabel: title,
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: ZTypography.screenTitle.copyWith(
              color: z.ink,
              fontSize: 20,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${toPersianDigits(widget.missing)} سکهٔ دیگه لازم داری.'
            '${PlatformFeatures.rewardedAds ? ' با دیدن یه تبلیغ ${toPersianDigits(GameConstants.rewardedAdCoins)} سکه هدیه بگیر.' : ''}',
            textAlign: TextAlign.center,
            style: ZTypography.body.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.65,
              color: z.ink60,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: ZSpacing.sm),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: ZTypography.metaLabel.copyWith(color: context.zs.coralInk),
            ),
          ],
          const SizedBox(height: 18),
          if (PlatformFeatures.rewardedAds) ...[
            ZDialogButton.primary(
              label:
                  _busy
                      ? '…'
                      : 'تماشای تبلیغ (+${toPersianDigits(GameConstants.rewardedAdCoins)} سکه)',
              onTap: _busy ? null : _watchAd,
            ),
            const SizedBox(height: 7),
          ],
          ZDialogButton.secondary(
            label: 'بستن',
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}

/// Dashed-border letter tile — the "type your next word" placeholder that
/// closes both ZSolo's and ZPlay's chain views.
class ZDashedTile extends StatelessWidget {
  final String letter;
  final double size;

  const ZDashedTile({
    super.key,
    required this.letter,
    this.size = ZTileSize.prompt,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return CustomPaint(
      painter: DashedBorderPainter(radius: 10, color: z.line),
      child: SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Text(
            letter,
            style: ZTypography.chainWordActive.copyWith(
              color: z.ink40,
              fontSize: size * 0.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// Restyled word-input bar — same functional contract as the legacy
/// `WordInput` (controller/focus/submit), redrawn on tokens: rounded input
/// with a 2px `ink` border + coral caret bar, `teal` send tile with a
/// solid offset edge.
class ZWordInput extends StatefulWidget {
  final String? startLetter;

  /// Which letter of the word must be [startLetter] (1 = the first; a Daily
  /// variant's 2/3 — the tile then carries a small position badge).
  final int linkPosition;
  final bool enabled;
  final String? hintWord;
  final void Function(String word) onSubmit;
  final bool isOpponentThinking;
  final String opponentLabel;

  /// Opt-in "A · mascot-led" look: one chunky card with the required-letter
  /// tile, the field and a teal send button. Typing is unchanged (the whole
  /// word is entered; the tile is only a cue).
  final bool chunky;

  /// Chunky only: once the typed word has at least this many letters, an
  /// amber «کلمهٔ بلند · N امتیاز بیشتر» tag floats over the card with the
  /// bonus this word would earn (`GameBloc.longWordBonus`) — the scoring rule
  /// made visible while typing. Null = no tag.
  final int? longWordMinLength;

  /// Chunky thinking card only: a widget standing at its end (the mascot of
  /// ZVersus). Null = the text stays centred.
  final Widget? thinkingAccessory;

  /// Typing comes from the in-game [ZPersianKeyboard] (which edits
  /// [controller]): the system keyboard stays hidden (`TextInputType.none`),
  /// the field takes focus by itself so the caret shows, and the card has no
  /// send tile of its own (the keyboard has the send key). Chunky only.
  final bool customKeyboard;

  /// The field's text/focus when the caller also drives them (the keyboard).
  /// Null = the widget owns its own.
  final TextEditingController? controller;
  final FocusNode? focusNode;

  /// Replaces the «start with X» hint (the footer's message mode).
  final String? hintText;

  const ZWordInput({
    super.key,
    this.hintText,
    this.startLetter,
    this.linkPosition = 1,
    required this.enabled,
    this.hintWord,
    required this.onSubmit,
    this.isOpponentThinking = false,
    this.opponentLabel = 'حریف',
    this.chunky = false,
    this.longWordMinLength,
    this.thinkingAccessory,
    this.customKeyboard = false,
    this.controller,
    this.focusNode,
  });

  @override
  State<ZWordInput> createState() => _ZWordInputState();
}

class _ZWordInputState extends State<ZWordInput> {
  late final TextEditingController _controller =
      widget.controller ?? TextEditingController();
  late final FocusNode _focusNode = widget.focusNode ?? FocusNode();

  @override
  void didUpdateWidget(ZWordInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hintWord != null && widget.hintWord != oldWidget.hintWord) {
      _controller.text = widget.hintWord!;
      _controller.selection = TextSelection.fromPosition(
        TextPosition(offset: _controller.text.length),
      );
    }
  }

  @override
  void dispose() {
    if (widget.controller == null) _controller.dispose();
    if (widget.focusNode == null) _focusNode.dispose();
    super.dispose();
  }

  void _submit() {
    final word = _controller.text.trim();
    if (word.isEmpty || !widget.enabled) return;
    widget.onSubmit(word);
    _controller.clear();
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;

    if (widget.isOpponentThinking) {
      if (widget.chunky) return _buildChunkyThinking(context);
      return Container(
        width: double.infinity,
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: z.paper,
          borderRadius: BorderRadius.circular(ZRadius.cardMin),
          border: Border.all(color: z.line),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: z.ink40),
            ),
            const SizedBox(width: ZSpacing.sm),
            Text(
              '${widget.opponentLabel} در حال فکر کردن…',
              style: ZTypography.body.copyWith(
                color: z.ink60,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (widget.chunky) return _buildChunky(context);

    return Row(
      children: [
        Expanded(
          child: Container(
            height: 52,
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: z.paper,
              borderRadius: BorderRadius.circular(ZRadius.cardMin),
              border: Border.all(color: z.ink, width: 2),
            ),
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              enabled: widget.enabled,
              // Keyboard word suggestions would hand the player free answers.
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              textAlign: TextAlign.start,
              cursorColor: z.coral,
              cursorWidth: 2,
              style: ZTypography.cardTitle.copyWith(color: z.ink, fontSize: 19),
              decoration: InputDecoration(
                border: InputBorder.none,
                filled: false,
                isCollapsed: true,
                hintText:
                    widget.startLetter != null
                        ? _letterHint(widget.startLetter!, widget.linkPosition)
                        : 'اولین کلمه رو بنویس…',

                hintStyle: ZTypography.body.copyWith(color: z.ink40),
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
        ),
        const SizedBox(width: ZSpacing.sm),
        GestureDetector(
          onTap: widget.enabled ? _submit : null,
          child: Container(
            width: 64,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: widget.enabled ? z.teal : z.wash,
              borderRadius: BorderRadius.circular(ZRadius.cardMin),
              boxShadow:
                  widget.enabled
                      ? ZElevation.solidEdge(
                        z.tealDeep,
                        depth: ZElevation.buttonDepth,
                      )
                      : null,
            ),
            child: Text(
              'بفرست',
              style: ZTypography.button.copyWith(
                color: widget.enabled ? z.onTeal : z.ink40,
                fontSize: 14,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Chunky stand-in for the card while the opponent plays (the clock is off).
  Widget _buildChunkyThinking(BuildContext context) {
    final z = context.z;
    return ChunkyBox(
      fill: z.surface,
      depth: ZGame.depthMd - 1,
      radius: ZGame.gameInputRadius,
      highlight: false,
      height: ZGame.gameInputHeight,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // A spinner would keep scheduling frames under reduced motion.
          if (!homeReducedMotion(context)) ...[
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 3, color: z.ink60),
            ),
            const SizedBox(width: 10),
          ],
          Flexible(
            child: Text(
              '${widget.opponentLabel} در حال فکر کردن…',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: z.ink,
                fontWeight: FontWeight.w800,
                fontSize: 16,
              ),
            ),
          ),
          if (widget.thinkingAccessory != null) ...[
            const SizedBox(width: 8),
            widget.thinkingAccessory!,
          ],
        ],
      ),
    );
  }

  Widget _buildChunky(BuildContext context) {
    final card = _buildChunkyCard(context);
    final min = widget.longWordMinLength;
    if (min == null) return card;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        card,
        PositionedDirectional(
          top: -14,
          end: 14,
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (context, value, _) {
              final letters = GameBloc.letterCount(value.text.trim());
              return _LongWordCue(
                visible: letters >= min,
                // Hidden, it still names the smallest bonus.
                bonus: GameBloc.longWordBonus(letters < min ? min : letters),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildChunkyCard(BuildContext context) {
    final z = context.z;
    final letter = widget.startLetter;
    final ink = svgHex(widget.enabled ? z.onTeal : z.ink40);

    return ChunkyBox(
      fill: z.surface,
      depth: ZGame.depthMd - 1,
      radius: ZGame.gameInputRadius,
      highlight: false,
      height: ZGame.gameInputHeight,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          if (letter != null) ...[
            ChunkyBox(
              fill: z.teal,
              deep: z.tealDeep,
              depth: ZGame.depthSm,
              radius: 13,
              width: 46,
              height: 46,
              alignment: Alignment.center,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Text(
                    letter,
                    style: TextStyle(
                      color: z.onTeal,
                      fontWeight: FontWeight.w900,
                      fontSize: 26,
                      height: 1,
                    ),
                  ),
                  if (widget.linkPosition > 1)
                    PositionedDirectional(
                      top: -9,
                      end: -9,
                      child: _LinkPositionBadge(position: widget.linkPosition),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              enabled: widget.enabled,
              keyboardType: widget.customKeyboard ? TextInputType.none : null,
              // A focused field blinks its caret forever; reduced motion skips it.
              autofocus: widget.customKeyboard && !homeReducedMotion(context),
              // Keyboard word suggestions would hand the player free answers.
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              textAlign: TextAlign.start,
              textInputAction: TextInputAction.send,
              cursorColor: z.teal,
              cursorWidth: 3,
              style: TextStyle(
                color: z.ink,
                fontWeight: FontWeight.w900,
                fontSize: 26,
                height: 1.3,
              ),
              decoration: InputDecoration(
                border: InputBorder.none,
                filled: false,
                isCollapsed: true,
                hintText:
                    widget.hintText ??
                    (letter != null
                        ? _letterHint(letter, widget.linkPosition)
                        : 'اولین کلمه رو بنویس…'),
                hintStyle: TextStyle(
                  color: z.ink60,
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
          if (!widget.customKeyboard) ...[
            const SizedBox(width: 10),
            ChunkyPressable(
              depth: ZGame.depthMd - 1,
              onTap: widget.enabled ? _submit : null,
              semanticLabel: 'بفرست',
              builder:
                  (context, depth, _) => ChunkyBox(
                    fill: widget.enabled ? z.teal : z.wash,
                    deep: widget.enabled ? z.tealDeep : null,
                    depth: widget.enabled ? depth : 0,
                    radius: 16,
                    highlight: widget.enabled,
                    width: ZGame.gameSendWidth,
                    height: ZGame.gameSendHeight,
                    alignment: Alignment.center,
                    child: SvgPicture.string(
                      '<svg viewBox="0 0 24 24" fill="none" stroke="$ink" stroke-width="3.4" stroke-linecap="round" stroke-linejoin="round"><path d="M19 12H5M11 6l-6 6 6 6"/></svg>',
                      width: 24,
                      height: 24,
                    ),
                  ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Canvas `pop` tag over the input card: scales/fades in while the typed word
/// is long enough for the long-word bonus, naming the points it adds.
class _LongWordCue extends StatelessWidget {
  final bool visible;
  final int bonus;

  const _LongWordCue({required this.visible, required this.bonus});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final label = 'کلمهٔ بلند · ${toPersianDigits(bonus)} امتیاز بیشتر';
    final duration =
        homeReducedMotion(context)
            ? Duration.zero
            : const Duration(milliseconds: 160);
    return IgnorePointer(
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedScale(
          scale: visible ? 1 : .7,
          duration: duration,
          curve: Curves.easeOutBack,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: duration,
            child: Semantics(
              label: label,
              child: ZChunkPill(
                fill: z.amber,
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: z.onAmber,
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The field's hint: «کلمه‌ای با «ن»…», or «حرف دومش «ن»…» in a Daily variant.
String _letterHint(String letter, int position) =>
    position <= 1 ? 'کلمه‌ای با «$letter»…' : '${linkCue(letter, position)}…';

/// «۲» — the small amber disc on the required-letter tile of a harder Daily
/// variant: which letter of the word it has to be.
class _LinkPositionBadge extends StatelessWidget {
  final int position;

  const _LinkPositionBadge({required this.position});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Semantics(
      label: 'حرف ${linkOrdinal(position)}',
      excludeSemantics: true,
      child: Container(
        width: 20,
        height: 20,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: z.amber,
          shape: BoxShape.circle,
          border: Border.all(color: context.zs.outline, width: 2),
        ),
        child: Text(
          toPersianDigits(position),
          style: TextStyle(
            color: z.onAmber,
            fontWeight: FontWeight.w900,
            fontSize: 11,
            height: 1,
          ),
        ),
      ),
    );
  }
}
