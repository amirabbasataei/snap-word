import 'package:wordchain/features/party/data/party_models.dart';

/// Pure mirrors of `internal/party/rules.go`, for what the server does not send.
/// The game itself is the server's: nothing here decides anything.
abstract final class PartyRules {
  /// The turn timer of [round] (from 1): it drops each round, down to the floor.
  static int turnMs(PartySettings s, int round) {
    final ms =
        s.turnSeconds * 1000 - (round - 1) * (s.dropSeconds * 1000).round();
    final floor = s.floorSeconds * 1000;
    return ms > floor ? ms : floor;
  }

  /// Whole seconds for a clock: a started second counts.
  static int seconds(int ms) => (ms / 1000).ceil();

  /// The letter a word ends with, skipping the half-space.
  static String? lastLetter(String word) {
    final runes = word.trim().runes.where((r) => r != 0x200C);
    return runes.isEmpty ? null : String.fromCharCode(runes.last);
  }
}
