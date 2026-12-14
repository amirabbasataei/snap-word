import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_coin.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/home/view/widgets/home_level_dialog.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_rule_chips.dart';

/// Asks how the new room should be. Resolves to the settings, or null when the
/// player closes it.
Future<PartySettings?> showPartyCreateSheet(BuildContext context) =>
    showZDialog<PartySettings>(
      context,
      builder:
          (dialogContext) => PartyCreateSheet(
            onCreate: (s) => Navigator.of(dialogContext).pop(s),
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
    );

class PartyCreateSheet extends StatefulWidget {
  final PartySettings initial;
  final ValueChanged<PartySettings> onCreate;
  final VoidCallback onClose;

  /// Where the fields start scrolled to (debug and goldens).
  final double initialScrollOffset;

  const PartyCreateSheet({
    super.key,
    this.initial = const PartySettings(),
    required this.onCreate,
    required this.onClose,
    this.initialScrollOffset = 0,
  });

  @override
  State<PartyCreateSheet> createState() => _PartyCreateSheetState();
}

class _PartyCreateSheetState extends State<PartyCreateSheet> {
  late PartySettings _s = widget.initial;

  /// The rule whose letter picker is open.
  PartyRuleKind? _picking;

  late final _scroll = ScrollController(
    initialScrollOffset: widget.initialScrollOffset,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _set(PartySettings s) => setState(() => _s = s);

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final media = MediaQuery.of(context);
    // The header and «بساز» stay put; only the fields scroll. The dialog route
    // gives unbounded height, so the card is capped to the screen here.
    final maxHeight =
        media.size.height -
        media.padding.vertical -
        2 * ZGame.dialogInset -
        ZGame.dialogDepth;
    return ZDialogCard(
      semanticLabel: PartyCopy.create,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight - 34),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      PartyCopy.create,
                      style: partyText(20, FontWeight.w900, z.ink),
                    ),
                  ),
                  HomeDialogCloseButton(onTap: widget.onClose),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  controller: _scroll,
                  // The chunky outlines spill 3px past their boxes.
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _fields(context),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              ZDialogButton.primary(
                label: PartyCopy.submit,
                height: 52,
                radius: 18,
                depth: 4,
                fontSize: 18,
                onTap: () => widget.onCreate(_s),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _fields(BuildContext context) {
    final z = context.z;
    return [
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final mode in PartyMode.values) ...[
              if (mode.index > 0) const SizedBox(width: 8),
              Expanded(
                child: _ModeCard(
                  mode: mode,
                  selected: _s.mode == mode,
                  onTap: () => _set(_s.copyWith(mode: mode)),
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      _Field(
        label: PartyCopy.seatsField,
        child: _Stepper(
          name: PartyCopy.seatsField,
          text: '${toPersianDigits(_s.seats)} نفر',
          onLess:
              _s.seats > GameConstants.partyMinSeats
                  ? () => _set(_s.copyWith(seats: _s.seats - 1))
                  : null,
          onMore:
              _s.seats < GameConstants.partyMaxSeats
                  ? () => _set(_s.copyWith(seats: _s.seats + 1))
                  : null,
        ),
      ),
      _Field(
        label: PartyCopy.visibilityField,
        child: _Choices<bool>(
          values: const [false, true],
          selected: _s.private,
          label: (v) => v ? PartyCopy.private : PartyCopy.public,
          onSelect: (v) => _set(_s.copyWith(private: v)),
        ),
      ),
      _Field(
        label: PartyCopy.feeField,
        child: _Choices<int>(
          values: GameConstants.partyFeeOptions,
          selected: _s.fee,
          label: (v) => v == 0 ? PartyCopy.free : toPersianDigits(v),
          icon: (v) => v == 0 ? null : const ZCoin(size: 13),
          onSelect: (v) => _set(_s.copyWith(fee: v)),
        ),
      ),
      if (_s.fee > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            PartyCopy.prizeHint,
            style: partyText(11.5, FontWeight.w700, z.ink60, height: 1.6),
          ),
        ),
      if (_s.mode == PartyMode.race)
        _Field(
          label: PartyCopy.targetField,
          child: _Stepper(
            name: PartyCopy.targetField,
            text: toPersianDigits(_s.target),
            onLess:
                _s.target > GameConstants.partyTargetMin
                    ? () => _set(
                      _s.copyWith(
                        target: _s.target - GameConstants.partyTargetStep,
                      ),
                    )
                    : null,
            onMore:
                _s.target < GameConstants.partyTargetMax
                    ? () => _set(
                      _s.copyWith(
                        target: _s.target + GameConstants.partyTargetStep,
                      ),
                    )
                    : null,
          ),
        ),
      _Field(
        label: PartyCopy.turnField,
        child: _Stepper(
          name: PartyCopy.turnField,
          text: PartyCopy.seconds(_s.turnSeconds),
          onLess:
              _s.turnSeconds > GameConstants.partyTurnSecMin
                  ? () => _set(_s.copyWith(turnSeconds: _s.turnSeconds - 1))
                  : null,
          onMore:
              _s.turnSeconds < GameConstants.partyTurnSecMax
                  ? () => _set(_s.copyWith(turnSeconds: _s.turnSeconds + 1))
                  : null,
        ),
      ),
      _Field(label: PartyCopy.dropField, child: _dropStepper()),
      _Field(
        label: PartyCopy.floorField,
        child: _Stepper(
          name: PartyCopy.floorField,
          text: PartyCopy.seconds(_s.floorSeconds),
          onLess:
              _s.floorSeconds > GameConstants.partyFloorSecMin
                  ? () => _set(_s.copyWith(floorSeconds: _s.floorSeconds - 1))
                  : null,
          onMore:
              _s.floorSeconds < GameConstants.partyFloorSecMax
                  ? () => _set(_s.copyWith(floorSeconds: _s.floorSeconds + 1))
                  : null,
        ),
      ),
      const SizedBox(height: 8),
      Text(PartyCopy.rulesTitle, style: partyText(15, FontWeight.w900, z.ink)),
      Text(
        PartyCopy.rulesHint,
        style: partyText(11.5, FontWeight.w700, z.ink60, height: 1.6),
      ),
      const SizedBox(height: 6),
      for (final kind in PartyRuleKind.values) _ruleRow(context, kind),
    ];
  }

  Widget _dropStepper() {
    const options = GameConstants.partyDropOptions;
    final i = options.indexOf(_s.dropSeconds);
    return _Stepper(
      name: PartyCopy.dropField,
      text: PartyCopy.drop(_s.dropSeconds),
      onLess:
          i > 0 ? () => _set(_s.copyWith(dropSeconds: options[i - 1])) : null,
      onMore:
          i < options.length - 1
              ? () => _set(_s.copyWith(dropSeconds: options[i + 1]))
              : null,
    );
  }

  Widget _ruleRow(BuildContext context, PartyRuleKind kind) {
    final z = context.z;
    final a = partyRuleAccent(context, kind);
    final on = _s.enabled.contains(kind);
    final picking = _picking == kind && on;
    final letter = _s.letters[kind]!;
    final taken = _s.takenBesides(kind);

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: on ? a.tint : z.wash,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Row(
              children: [
                // The rule's letter; tapping it opens the pool.
                Semantics(
                  button: on,
                  label: 'حرف قانون ${PartyCopy.rule(kind)}: $letter',
                  excludeSemantics: true,
                  child: GestureDetector(
                    onTap:
                        on
                            ? () => setState(
                              () => _picking = picking ? null : kind,
                            )
                            : null,
                    child: _LetterKey(
                      letter: letter,
                      fill: on ? a.fill : z.surface,
                      color: on ? a.on : z.ink60,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          PartyIcons.rule(kind, on ? a.ink : z.ink60),
                          const SizedBox(width: 5),
                          Text(
                            PartyCopy.rule(kind),
                            style: partyText(14, FontWeight.w900, z.ink),
                          ),
                        ],
                      ),
                      Text(
                        PartyCopy.ruleHint(kind, _s.mode),
                        style: partyText(
                          11,
                          FontWeight.w700,
                          z.ink60,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                _Toggle(
                  label: PartyCopy.rule(kind),
                  value: on,
                  onTap: () => _set(_s.toggle(kind)),
                ),
              ],
            ),
            if (picking) ...[
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final l in GameConstants.partyRuleLetters) ...[
                      Semantics(
                        button: true,
                        selected: l == letter,
                        enabled: !taken.contains(l),
                        label: l,
                        excludeSemantics: true,
                        child: GestureDetector(
                          onTap:
                              taken.contains(l)
                                  ? null
                                  : () => setState(() {
                                    _s = _s.copyWith(
                                      letters: {..._s.letters, kind: l},
                                    );
                                    _picking = null;
                                  }),
                          child: Opacity(
                            opacity: taken.contains(l) ? .3 : 1,
                            child: _LetterKey(
                              letter: l,
                              fill: l == letter ? a.fill : z.surface,
                              color: l == letter ? a.on : z.ink,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LetterKey extends StatelessWidget {
  final String letter;
  final Color fill;
  final Color color;

  const _LetterKey({
    required this.letter,
    required this.fill,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => ChunkyBox(
    fill: fill,
    depth: 2,
    radius: 10,
    borderWidth: ZGame.outlineInner,
    highlight: false,
    width: 36,
    height: 36,
    alignment: Alignment.center,
    child: Text(
      letter,
      style: partyText(18, FontWeight.w900, color, height: 1.1),
    ),
  );
}

class _ModeCard extends StatelessWidget {
  final PartyMode mode;
  final bool selected;
  final VoidCallback onTap;

  const _ModeCard({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final a = partyModeAccent(context, mode);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: ChunkyBox(
            fill: selected ? a.fill : z.surface,
            deep: selected ? a.deep : null,
            depth: selected ? 4 : 2,
            radius: 18,
            highlight: false,
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                PartyIcons.mode(mode, selected ? a.on : z.ink, size: 24),
                const SizedBox(height: 3),
                Text(
                  PartyCopy.mode(mode),
                  textAlign: TextAlign.center,
                  style: partyText(
                    14,
                    FontWeight.w900,
                    selected ? a.on : z.ink,
                  ),
                ),
                Text(
                  PartyCopy.modeHint(mode),
                  textAlign: TextAlign.center,
                  style: partyText(
                    11,
                    FontWeight.w700,
                    selected ? a.on : z.ink60,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  final String label;
  final Widget child;

  const _Field({required this.label, required this.child});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Text(label, style: partyText(13, FontWeight.w900, context.z.ink)),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FittedBox(fit: BoxFit.scaleDown, child: child),
          ),
        ),
      ],
    ),
  );
}

/// «−  value  +». A null callback greys that end out.
class _Stepper extends StatelessWidget {
  final String name;
  final String text;
  final VoidCallback? onLess;
  final VoidCallback? onMore;

  const _Stepper({
    required this.name,
    required this.text,
    required this.onLess,
    required this.onMore,
  });

  Widget _button(
    BuildContext context,
    Widget Function(Color) icon,
    VoidCallback? onTap,
    String label,
  ) {
    final z = context.z;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // 36 drawn, 44 to touch.
        child: SizedBox(
          width: 44,
          height: 40,
          child: Center(
            child: ChunkyBox(
              fill: onTap == null ? z.wash : z.surface,
              depth: onTap == null ? 0 : 2,
              radius: 11,
              borderWidth: ZGame.outlineInner,
              highlight: false,
              width: 36,
              height: 34,
              alignment: Alignment.center,
              child: icon(onTap == null ? z.ink40 : z.ink),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _button(
        context,
        (c) => PartyIcons.minus(c, size: 15),
        onLess,
        '$name، کمتر',
      ),
      SizedBox(
        width: 82,
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: partyText(14, FontWeight.w900, context.z.ink),
        ),
      ),
      _button(
        context,
        (c) => PartyIcons.plus(c, size: 15),
        onMore,
        '$name، بیشتر',
      ),
    ],
  );
}

/// A row of chips, one selected.
class _Choices<T> extends StatelessWidget {
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final Widget? Function(T)? icon;
  final ValueChanged<T> onSelect;

  const _Choices({
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelect,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final v in values)
          Semantics(
            inMutuallyExclusiveGroup: true,
            checked: v == selected,
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(v),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: 5,
                  top: 3,
                  bottom: 3,
                ),
                child: ChunkyBox(
                  fill: v == selected ? z.indigo : z.surface,
                  depth: 2,
                  radius: 11,
                  borderWidth: ZGame.outlineInner,
                  highlight: false,
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label(v),
                        style: partyText(
                          13,
                          FontWeight.w900,
                          v == selected ? z.onIndigo : z.ink,
                        ),
                      ),
                      if (icon?.call(v) case final glyph?) ...[
                        const SizedBox(width: 3),
                        glyph,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  final String label;
  final bool value;
  final VoidCallback onTap;

  const _Toggle({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Semantics(
      toggled: value,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 40,
          child: Center(
            child: Container(
              width: 46,
              height: 26,
              padding: const EdgeInsets.all(2),
              alignment:
                  value
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
              decoration: BoxDecoration(
                color: value ? z.teal : z.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: context.zs.outline,
                  width: ZGame.outlineInner,
                ),
              ),
              child: Container(
                width: 17,
                height: 17,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: value ? z.surface : z.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
