import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/features/game/data/game_constants.dart';

/// Shown when the lobby wait ran out with nobody to play: nothing starts
/// until the player answers. Resolves to true for «بازی با حریف هوشمند», false
/// for «بی‌خیال» and for closing the dialog.
Future<bool> showLobbyAiOfferDialog(BuildContext context) async {
  final accepted = await showZDialog<bool>(
    context,
    builder:
        (dialogContext) => LobbyAiOfferDialog(
          onAccept: () => Navigator.of(dialogContext).pop(true),
          onDecline: () => Navigator.of(dialogContext).pop(false),
        ),
  );
  return accepted ?? false;
}

class LobbyAiOfferDialog extends StatelessWidget {
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  const LobbyAiOfferDialog({
    super.key,
    required this.onAccept,
    required this.onDecline,
  });

  static const title = 'می‌خوای با حریف هوشمند بازی کنی؟';

  static String get body =>
      'تو ${toPersianDigits(GameConstants.matchmakingAiFallbackSec)} ثانیه '
      'حریفی پیدا نشد.';

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ZDialogCard(
      semanticLabel: title,
      mascot: const ZMascot(
        mood: ZMascotMood.thinking,
        size: ZGame.dialogMascotSize,
        shadow: false,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: ZTypography.screenTitle.copyWith(
              color: z.ink,
              fontSize: 22,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: ZTypography.body.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.65,
              color: z.ink60,
            ),
          ),
          const SizedBox(height: 18),
          ZDialogButton.primary(label: 'آره، بازی کنیم', onTap: onAccept),
          const SizedBox(height: 7),
          ZDialogButton.secondary(label: 'بی‌خیال', onTap: onDecline),
        ],
      ),
    );
  }
}
