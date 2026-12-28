import 'package:flutter/widgets.dart';
import 'package:wordchain/features/game/data/game_constants.dart';

/// The text of a subscriber's own message, never longer than the server takes.
/// The game keyboard edits the controller directly, so the cap is applied here.
class ZMessageController extends TextEditingController {
  @override
  set value(TextEditingValue next) {
    const max = GameConstants.customMessageMaxRunes;
    if (next.text.runes.length > max) {
      final cut = String.fromCharCodes(next.text.runes.take(max));
      next = TextEditingValue(
        text: cut,
        selection: TextSelection.collapsed(offset: cut.length),
      );
    }
    super.value = next;
  }
}
