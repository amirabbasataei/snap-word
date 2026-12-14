import 'package:wordchain/core/services/audio_service.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/cubit/party_game_state.dart';
import 'package:wordchain/features/party/data/party_models.dart';

/// The sounds a change of a group game should make, from the existing effects.
/// Pure, like `soundsForTransition` of the 1v1 screens.
List<Sound> soundsForParty(PartyGameState prev, PartyGameState curr) {
  if (curr.phase == PartyGamePhase.playing &&
      (prev.phase == PartyGamePhase.connecting ||
          prev.phase == PartyGamePhase.waitingRoom)) {
    return const [Sound.matchFound];
  }
  if (curr.phase == PartyGamePhase.finished &&
      prev.phase == PartyGamePhase.playing) {
    final place =
        curr.result?.placings
            .where((p) => p.player.id == curr.myId)
            .firstOrNull
            ?.place;
    final won = place == 1 || place == 2;
    return [won ? Sound.win : Sound.lose];
  }
  if (curr.phase != PartyGamePhase.playing) return const [];

  final out = <Sound>[];
  if (curr.chain.length > prev.chain.length) {
    final last = curr.chain.last;
    if (last.playerId != curr.myId) {
      out.add(Sound.oppWord);
    } else if (GameBloc.letterCount(last.word) >
        GameConstants.longWordBonusFrom) {
      out.add(Sound.longWord);
    } else {
      out.add(Sound.accepted);
    }
    out.add(Sound.tileLand);
  }
  if (curr.rejection != null && curr.rejection != prev.rejection) {
    out.add(Sound.rejected);
  }
  final notice = curr.notice;
  if (notice != null && notice != prev.notice) {
    switch (notice.kind) {
      case PartyNoticeKind.reversed || PartyNoticeKind.skipped:
        out.add(Sound.toggle);
      case PartyNoticeKind.chose:
        out.add(Sound.hint);
      case PartyNoticeKind.plusCount || PartyNoticeKind.plusLength:
        out.add(Sound.shield);
      case PartyNoticeKind.timeout:
        out.add(Sound.timeout);
      case PartyNoticeKind.eliminated:
        if (notice.playerId == curr.myId) out.add(Sound.lifeLost);
      // Its own word has its own sound above.
      case PartyNoticeKind.rejected:
        break;
    }
  }
  if (curr.chooseSecondsLeft != null &&
      prev.chooseSecondsLeft == null &&
      curr.currentId == curr.myId) {
    out.add(Sound.hint);
  }
  if (curr.taunt != null &&
      curr.taunt != prev.taunt &&
      curr.taunt!.playerId != curr.myId) {
    out.add(Sound.taunt);
  }
  if (curr.currentId == curr.myId &&
      prev.currentId == curr.myId &&
      curr.secondsLeft < prev.secondsLeft &&
      curr.secondsLeft > 0 &&
      curr.secondsLeft <= GameConstants.tickFromSeconds) {
    out.add(Sound.tick);
  }
  return out;
}
