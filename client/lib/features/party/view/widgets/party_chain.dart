import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/motion.dart';
import 'package:wordchain/features/game/view/widgets/z_game_word.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

/// The middle of the table: the last words of the shared chain (newest
/// largest, older ones fading upward), the next letter, and what just
/// happened.
class PartyChain extends StatelessWidget {
  final PartyTableState state;

  /// Room the table gives the middle; decides how many words are shown.
  final double height;

  /// A short table: smaller words.
  final bool tight;

  const PartyChain({
    super.key,
    required this.state,
    required this.height,
    required this.tight,
  });

  /// The height [words] words take with what stands under them. The table
  /// sizes its seats from this.
  static double heightFor({
    required int words,
    required bool tight,
    bool notice = false,
    bool minLetters = false,
  }) =>
      (tight ? 38 : 46) +
      (words - 1) * (tight ? 29 : 37) +
      (tight ? 49 : 66) +
      (notice ? (tight ? 33 : 38) : 0) +
      (minLetters ? 30 : 0);

  /// What the middle of a game table should hold, best first.
  static List<Size> needs(bool tight) {
    Size need(int words, {bool notice = false}) => Size(
      130,
      heightFor(words: words, tight: tight, notice: notice),
    );
    return [need(3, notice: true), need(3), need(2)];
  }

  @override
  Widget build(BuildContext context) {
    final notice = state.notice;
    // Older words only take what is left (the table has already shrunk its
    // seats as far as it could), so nothing has to be squeezed.
    var count = 4;
    while (count > 1 &&
        heightFor(
              words: count,
              tight: tight,
              notice: notice != null,
              minLetters: state.minLetters > 0,
            ) >
            height + 3) {
      count--;
    }
    final all = state.words;
    final from = all.length > count ? all.length - count : 0;
    final shown = all.sublist(from);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) SizedBox(height: tight ? 3 : 7),
          _WordPill(
            word: shown[i],
            index: from + i,
            age: shown.length - 1 - i,
            tight: tight,
          ),
        ],
        SizedBox(height: tight ? 6 : 10),
        if (state.nextLetter != null)
          _NextLetter(letter: state.nextLetter!, size: tight ? 40 : 52)
        else
          Text(
            'اولین کلمه',
            style: partyText(14, FontWeight.w900, context.z.ink60),
          ),
        if (state.minLetters > 0) ...[
          const SizedBox(height: 6),
          _Note(
            text: PartyCopy.minLetters(state.minLetters),
            fill: context.z.amber,
            color: context.z.onAmber,
          ),
        ],
        if (notice != null) ...[
          SizedBox(height: tight ? 4 : 8),
          PartyNoticePill(
            notice: notice,
            name:
                notice.playerId == state.me.id
                    ? PartyCopy.you
                    : state.player(notice.playerId)?.name ?? '',
          ),
        ],
      ],
    );
  }
}

class _WordPill extends StatelessWidget {
  final String word;
  final int index;

  /// 0 = the newest.
  final int age;
  final bool tight;

  const _WordPill({
    required this.word,
    required this.index,
    required this.age,
    required this.tight,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final size = switch (age) {
      0 => tight ? 19.0 : 23.0,
      1 => tight ? 14.0 : 17.0,
      _ => tight ? 12.5 : 14.5,
    };
    final opacity = switch (age) {
      0 => 1.0,
      1 => .85,
      2 => .62,
      _ => .42,
    };
    return Opacity(
      opacity: opacity,
      child: ChunkyBox(
        fill: zs.tile,
        deep: age == 0 ? zs.tileDeep : null,
        depth: age == 0 ? 4 : 2,
        radius: 14,
        borderWidth: age == 0 ? ZGame.outline : ZGame.outlineInner,
        highlight: false,
        padding: EdgeInsets.symmetric(
          horizontal: age == 0 ? 16 : 12,
          vertical: age == 0 ? (tight ? 2 : 3) : 1,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            zChainWordSpan(
              context,
              word: word,
              index: index,
              fontSize: size,
              color: z.ink,
            ),
            style: const TextStyle(height: 1.45),
            strutStyle: StrutStyle(
              fontSize: size,
              height: 1.45,
              forceStrutHeight: true,
            ),
          ),
        ),
      ),
    );
  }
}

class _NextLetter extends StatelessWidget {
  final String letter;
  final double size;

  const _NextLetter({required this.letter, required this.size});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Semantics(
      label: 'حرف بعدی: $letter',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: ChunkyBox(
          fill: z.teal,
          deep: z.tealDeep,
          depth: 4,
          radius: 16,
          width: size,
          height: size,
          alignment: Alignment.center,
          child: Text(
            letter,
            style: partyText(size * .58, FontWeight.w900, z.onTeal, height: 1.1),
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  final String text;
  final Color fill;
  final Color color;
  final Widget? icon;

  const _Note({
    required this.text,
    required this.fill,
    required this.color,
    this.icon,
  });

  @override
  Widget build(BuildContext context) => ChunkyBox(
    fill: fill,
    depth: 2,
    radius: 14,
    borderWidth: ZGame.outlineInner,
    highlight: false,
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[icon!, const SizedBox(width: 5)],
        Flexible(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: partyText(12.5, FontWeight.w900, color, height: 1.4),
          ),
        ),
      ],
    ),
  );
}

/// The one-line announcement of a rule, a miss or a timeout; pops in.
class PartyNoticePill extends StatelessWidget {
  final PartyNotice notice;
  final String name;

  const PartyNoticePill({super.key, required this.notice, required this.name});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final (fill, color, PartyRuleKind? rule) = switch (notice.kind) {
      PartyNoticeKind.reversed => (z.indigo, z.onIndigo, PartyRuleKind.reverse),
      PartyNoticeKind.skipped => (z.coral, zs.onCoralSm, PartyRuleKind.skip),
      PartyNoticeKind.chose => (z.teal, z.onTeal, PartyRuleKind.choose),
      PartyNoticeKind.plusCount ||
      PartyNoticeKind.plusLength => (z.amber, z.onAmber, PartyRuleKind.plus),
      _ => (z.coral, zs.onCoralSm, null),
    };
    final reduced = homeReducedMotion(context);
    return Semantics(
      liveRegion: true,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(notice),
        tween: Tween(begin: reduced ? 1 : .6, end: 1),
        duration: reduced ? Duration.zero : const Duration(milliseconds: 320),
        curve: Curves.easeOutBack,
        builder:
            (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
        child: _Note(
          text: PartyCopy.notice(notice, name),
          fill: fill,
          color: color,
          icon: rule == null ? null : PartyIcons.rule(rule, color, size: 14),
        ),
      ),
    );
  }
}
