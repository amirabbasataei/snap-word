import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// The round «جدول» button of Home. It takes the place and shape of
/// `HomeTournamentButton` once «اتاق» has the board's tab (Phase 31): same
/// column width and disc position, a podium glyph, no pill and no badge.
class HomeBoardButton extends StatelessWidget {
  final VoidCallback onTap;

  const HomeBoardButton({super.key, required this.onTap});

  static const label = 'جدول';

  /// Column width, as the tournament button's.
  static const width = 96.0;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final outline = svgHex(context.zs.outline);
    final face = svgHex(z.surface);
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        container: true,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The tournament button's pill slot, so the disc stays put.
              const SizedBox(height: 27),
              SizedBox(
                width: 66,
                height: 66 + ZGame.depthMd,
                child: ChunkyPressable(
                  depth: ZGame.depthMd,
                  onTap: onTap,
                  builder:
                      (context, depth, _) => ChunkyBox(
                        fill: z.amber,
                        deep: z.amberDeep,
                        circle: true,
                        depth: depth,
                        width: 66,
                        height: 66,
                        alignment: Alignment.center,
                        child: SvgPicture.string(
                          '<svg viewBox="0 0 24 24" fill="$face" stroke="$outline" '
                          'stroke-width="2" stroke-linejoin="round">'
                          '<path d="M8.5 8h7v13h-7z"/><path d="M2 12.5h6.5V21H2z"/>'
                          '<path d="M15.5 10.5H22V21h-6.5z"/>'
                          '<path d="M12 1l1 2 2 .3-1.5 1.5.4 2-1.9-1-1.9 1 .4-2L9 3.3 11 3z"/>'
                          '</svg>',
                          width: 38,
                          height: 38,
                        ),
                      ),
                ),
              ),
              const SizedBox(height: 5),
              TournamentChip(
                text: label,
                fill: z.surface,
                color: z.ink,
                height: 24,
                fontSize: 13,
                hPad: 12,
                border: 2.5,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
