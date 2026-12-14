import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/core/widgets/z_coin.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

/// Small pieces shared by the group room screens.

TextStyle partyText(
  double size,
  FontWeight weight,
  Color color, {
  double height = 1.3,
}) => ZTypography.button.copyWith(
  fontSize: size,
  fontWeight: weight,
  height: height,
  color: color,
);

/// The accent of a room's mode.
({Color fill, Color deep, Color on}) partyModeAccent(
  BuildContext context,
  PartyMode mode,
) {
  final z = context.z;
  return switch (mode) {
    PartyMode.race => (fill: z.indigo, deep: z.indigoDeep, on: z.onIndigo),
    PartyMode.elimination => (fill: z.coral, deep: z.coralDeep, on: z.onCoral),
  };
}

/// Entry fee as coin + amount, or «رایگان».
class PartyFeePill extends StatelessWidget {
  final int fee;

  const PartyFeePill({super.key, required this.fee});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ChunkyBox(
      fill: fee == 0 ? z.tintTeal : z.wash,
      depth: 0,
      radius: 999,
      borderWidth: ZGame.outlineInner,
      highlight: false,
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (fee > 0) ...[const ZCoin(size: 16), const SizedBox(width: 4)],
          Text(
            fee == 0 ? PartyCopy.free : formatPersianNumber(fee),
            style: partyText(13, FontWeight.w900, z.ink, height: 1),
          ),
        ],
      ),
    );
  }
}

/// A labelled chunky button, filled in an accent or neutral. A null [onTap]
/// draws the flat disabled look.
class PartyButton extends StatelessWidget {
  final String label;
  final String? caption;
  final VoidCallback? onTap;

  /// Null draws the neutral surface button.
  final ({Color fill, Color deep, Color on})? accent;
  final Widget Function(Color color)? icon;
  final double height;
  final double fontSize;

  const PartyButton({
    super.key,
    required this.label,
    required this.onTap,
    this.caption,
    this.accent,
    this.icon,
    this.height = 52,
    this.fontSize = 16,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final disabled = onTap == null;
    final fill = disabled ? z.wash : accent?.fill ?? z.surface;
    final deep = disabled ? null : accent?.deep ?? context.zs.tileDeep;
    final ink = disabled ? z.ink60 : accent?.on ?? z.ink;

    Widget box(double depth) => ChunkyBox(
      fill: fill,
      deep: deep,
      depth: disabled ? 0 : depth,
      radius: 18,
      highlight: !disabled && accent != null,
      height: height,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[icon!(ink), const SizedBox(width: 8)],
                Text(
                  label,
                  style: partyText(fontSize, FontWeight.w900, ink, height: 1.2),
                ),
              ],
            ),
            if (caption != null)
              Text(
                caption!,
                style: partyText(11.5, FontWeight.w800, ink, height: 1.3),
              ),
          ],
        ),
      ),
    );

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child:
          disabled
              ? Semantics(
                button: true,
                enabled: false,
                child: Padding(
                  // The live button reserves its edge; keep the layout still.
                  padding: const EdgeInsets.only(
                    bottom: ZGame.depthSm + 1 + ZGame.outline,
                  ),
                  child: box(0),
                ),
              )
              : ChunkyPressable(
                depth: ZGame.depthSm + 1,
                onTap: onTap,
                semanticLabel:
                    caption == null ? label : '$label، ${caption!}',
                builder:
                    (context, depth, _) => ExcludeSemantics(child: box(depth)),
              ),
    );
  }
}
