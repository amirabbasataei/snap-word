import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/z_countdown_ring.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

/// The middle of the table while someone picks who goes next («انتخاب»). The
/// chooser is asked to tap a seat; everyone else is told who is choosing.
class PartyChoosePicker extends StatelessWidget {
  final int secondsLeft;

  /// Null: the local player is choosing.
  final String? chooserName;

  /// A short table: a smaller ring and prompt.
  final bool tight;

  /// The whole window, from the server's config.
  final int totalSeconds;

  const PartyChoosePicker({
    super.key,
    required this.secondsLeft,
    this.chooserName,
    this.tight = false,
    this.totalSeconds = GameConstants.partyChooseSec,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final mine = chooserName == null;
    return Semantics(
      liveRegion: true,
      child: ChunkyBox(
        fill: z.surface,
        depth: 4,
        radius: 20,
        highlight: false,
        padding: EdgeInsets.all(tight ? 6 : 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ZCountdownRing(
              size: tight ? 56 : 72,
              progress: (secondsLeft / totalSeconds).clamp(0.0, 1.0),
              arc: mine ? z.teal : z.indigo,
              child: Text(
                toPersianDigits(secondsLeft),
                style: partyText(
                  tight ? 19 : 24,
                  FontWeight.w900,
                  z.ink,
                  height: 1,
                ),
              ),
            ),
            SizedBox(height: tight ? 3 : 6),
            Text(
              mine ? PartyCopy.chooseTitle : PartyCopy.choosing(chooserName!),
              textAlign: TextAlign.center,
              style: partyText(
                mine ? (tight ? 14 : 17) : (tight ? 12 : 13.5),
                FontWeight.w900,
                z.ink,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
