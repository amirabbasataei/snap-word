import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/features/home/view/widgets/home_icons.dart';
import 'package:wordchain/features/home/view/widgets/home_level_dialog.dart';

/// What Home's «بازی» button can start.
enum HomePlayMode {
  /// Alone against the clock: one chain, only the player's words.
  solo,

  /// Alternating turns on one chain with the on-device AI (level asked next).
  ai,
}

/// Asks how to play (Home's «بازی» button): alone or against the AI. Like the
/// Daily type picker there is no start button, tapping a card chooses it.
/// Resolves to the mode, or null when the dialog is closed.
Future<HomePlayMode?> showHomePlayDialog(BuildContext context) =>
    showZDialog<HomePlayMode>(
      context,
      barrierLabel: 'بستن',
      builder:
          (dialogContext) => HomePlayDialog(
            onSelect: (m) => Navigator.of(dialogContext).pop(m),
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
    );

class HomePlayDialog extends StatelessWidget {
  final ValueChanged<HomePlayMode> onSelect;
  final VoidCallback onClose;

  const HomePlayDialog({
    super.key,
    required this.onSelect,
    required this.onClose,
  });

  static const title = 'چطوری بازی کنیم؟';
  static const subtitle = 'تنها، یا با حریف هوشمند';
  static const soloTitle = 'تک‌نفره';
  static const soloHint = 'خودت و زنجیر کلمه‌ها. هر چقدر که بتونی';
  static const aiTitle = 'حریف هوشمند';
  static const aiHint = 'نوبتی روی یه زنجیر، با سه سطح سختی';

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ZDialogCard(
      semanticLabel: title,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: ZTypography.screenTitle.copyWith(
                        fontSize: 20,
                        height: 1.25,
                        color: z.ink,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: ZTypography.body.copyWith(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        height: 1.5,
                        color: z.ink60,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              HomeDialogCloseButton(onTap: onClose),
            ],
          ),
          const SizedBox(height: 12),
          _ModeCard(
            accent: ZDialogAccent.teal,
            title: soloTitle,
            hint: soloHint,
            icon: const _SoloIcon(),
            onTap: () => onSelect(HomePlayMode.solo),
          ),
          _ModeCard(
            accent: ZDialogAccent.indigo,
            title: aiTitle,
            hint: aiHint,
            icon: const HomeSvg(HomeGlyph.robot, width: 34, height: 32),
            onTap: () => onSelect(HomePlayMode.ai),
          ),
        ],
      ),
    );
  }
}

/// One choice: accent tile with its icon, title and a one-line hint, on a
/// chunky card that sinks when pressed (like the Daily type cards).
class _ModeCard extends StatelessWidget {
  final ZDialogAccent accent;
  final String title;
  final String hint;
  final Widget icon;
  final VoidCallback onTap;

  const _ModeCard({
    required this.accent,
    required this.title,
    required this.hint,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final (fill, deep) = switch (accent) {
      ZDialogAccent.teal => (z.teal, z.tealDeep),
      ZDialogAccent.amber => (z.amber, z.amberDeep),
      ZDialogAccent.coral => (z.coral, z.coralDeep),
      ZDialogAccent.indigo => (z.indigo, z.indigoDeep),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ChunkyPressable(
        depth: 4,
        onTap: onTap,
        semanticLabel: '$title، $hint',
        builder:
            (context, depth, pressed) => ChunkyBox(
              fill: z.paper,
              deep: deep,
              depth: depth,
              radius: 20,
              highlight: false,
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  ChunkyBox(
                    fill: fill,
                    depth: 0,
                    radius: 16,
                    width: 56,
                    height: 56,
                    alignment: Alignment.center,
                    child: icon,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: ZTypography.button.copyWith(
                            fontSize: 17,
                            height: 1.3,
                            color: z.ink,
                          ),
                        ),
                        Text(
                          hint,
                          style: ZTypography.body.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            height: 1.5,
                            color: z.ink60,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  SvgPicture.string(
                    // «›» pointing to the card's end side in RTL.
                    '<svg viewBox="0 0 24 24" fill="none" stroke="${svgHex(z.ink60)}" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"><path d="M15 5l-7 7 7 7"/></svg>',
                    width: 18,
                    height: 18,
                  ),
                ],
              ),
            ),
      ),
    );
  }
}

/// A lone player: head over shoulders, drawn like the robot face (outline
/// stroke, surface fill).
class _SoloIcon extends StatelessWidget {
  const _SoloIcon();

  @override
  Widget build(BuildContext context) {
    final o = svgHex(context.zs.outline);
    final surface = svgHex(context.z.surface);
    return SvgPicture.string(
      '<svg viewBox="0 0 42 40"><circle cx="21" cy="13" r="7" fill="$surface" stroke="$o" stroke-width="3.5"/><path d="M8 35c0-8 6-12 13-12s13 4 13 12z" fill="$surface" stroke="$o" stroke-width="3.5" stroke-linejoin="round"/></svg>',
      width: 34,
      height: 32,
    );
  }
}
