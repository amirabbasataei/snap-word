import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

/// The accent of a letter rule: the same everywhere a rule is shown.
({Color fill, Color on, Color tint, Color ink}) partyRuleAccent(
  BuildContext context,
  PartyRuleKind kind,
) {
  final z = context.z;
  final zs = context.zs;
  return switch (kind) {
    PartyRuleKind.reverse => (
      fill: z.indigo,
      on: z.onIndigo,
      tint: z.tintIndigo,
      ink: zs.indigoInk,
    ),
    PartyRuleKind.skip => (
      fill: z.coral,
      on: z.onCoral,
      tint: z.tintCoral,
      ink: zs.coralInk,
    ),
    PartyRuleKind.choose => (
      fill: z.teal,
      on: z.onTeal,
      tint: z.tintTeal,
      ink: zs.tealInk,
    ),
    PartyRuleKind.plus => (
      fill: z.amber,
      on: z.onAmber,
      tint: z.wash,
      ink: zs.amberInk,
    ),
  };
}

/// One rule: its letter, its glyph and (unless [compact]) its name. [lit]
/// fills it: the word being typed ends with its letter.
class PartyRuleChip extends StatelessWidget {
  final PartyRule rule;
  final bool lit;
  final bool compact;

  const PartyRuleChip({
    super.key,
    required this.rule,
    this.lit = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final a = partyRuleAccent(context, rule.kind);
    final ink = lit ? a.on : a.ink;
    return Semantics(
      label: '${PartyCopy.rule(rule.kind)} با حرف ${rule.letter}',
      selected: lit,
      excludeSemantics: true,
      child: AnimatedScale(
        scale: lit ? 1.08 : 1,
        duration:
            MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
        curve: Curves.easeOutBack,
        child: ChunkyBox(
          fill: lit ? a.fill : a.tint,
          depth: lit ? 3 : 0,
          radius: 999,
          borderWidth: 2,
          highlight: false,
          height: compact ? 26 : 30,
          padding: const EdgeInsetsDirectional.only(start: 3, end: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: compact ? 18 : 22,
                height: compact ? 18 : 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: lit ? z.surface : a.fill,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  rule.letter,
                  style: partyText(
                    compact ? 11.5 : 13,
                    FontWeight.w900,
                    lit ? z.ink : a.on,
                    height: 1,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              PartyIcons.rule(rule.kind, ink, size: compact ? 12 : 14),
              if (!compact) ...[
                const SizedBox(width: 4),
                Text(
                  PartyCopy.rule(rule.kind),
                  style: partyText(12, FontWeight.w900, ink, height: 1),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The row of active rules under the game header, so everyone always knows
/// which endings do what. A rule whose letter is [litLetter] lights up.
class PartyRuleChips extends StatelessWidget {
  final List<PartyRule> rules;
  final String? litLetter;

  /// A lower row for short phones, where the table needs the height.
  final bool dense;

  const PartyRuleChips({
    super.key,
    required this.rules,
    this.litLetter,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: SizedBox(
        height: dense ? 27 : 34,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rules.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                PartyRuleChip(rule: rules[i], lit: rules[i].letter == litLetter),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
