import 'package:equatable/equatable.dart';

sealed class GameEvent extends Equatable {
  const GameEvent();
}

class GameStarted extends GameEvent {
  final String mode; // classic | daily
  final String
  opponentType; // solo | ai_easy | ai_medium | ai_hard | multiplayer
  final int? resumeMatchId; // null = new game (solo/AI only)
  final String? roomId; // multiplayer WS room ID
  final String? myPlayerId; // authenticated user's UUID
  final String?
  startLetter; // daily challenge: forces the first required letter

  /// Daily only: the letter position that links words (1 classic, 2/3 the
  /// harder variants, `GameConstants.dailyVariants`). Ignored by other modes.
  final int linkPosition;

  /// A «تورنمنت» duel: a loss is final, there is no continue offer.
  final bool tournament;

  const GameStarted({
    required this.mode,
    required this.opponentType,
    this.resumeMatchId,
    this.roomId,
    this.myPlayerId,
    this.startLetter,
    this.linkPosition = 1,
    this.tournament = false,
  });

  @override
  List<Object?> get props => [
    mode,
    opponentType,
    resumeMatchId,
    roomId,
    myPlayerId,
    startLetter,
    linkPosition,
    tournament,
  ];
}

class WordSubmitted extends GameEvent {
  final String word;

  const WordSubmitted(this.word);

  @override
  List<Object?> get props => [word];
}

class HintRequested extends GameEvent {
  const HintRequested();

  @override
  List<Object?> get props => [];
}

class PowerupRequested extends GameEvent {
  final String type; // hint | extra_time | shield

  const PowerupRequested(this.type);

  @override
  List<Object?> get props => [type];
}

/// Sends a preset taunt (premium perk, multiplayer only). The server checks the
/// subscription and rate limits; the UI only gates the button for convenience.
class TauntSent extends GameEvent {
  final String tauntId;

  const TauntSent(this.tauntId);

  @override
  List<Object?> get props => [tauntId];
}

/// Sends a subscriber's own message (premium perk, multiplayer only). The
/// server cleans and length-caps the text, re-checks the subscription, applies
/// the taunts' rate limits and stores the message.
class MessageSent extends GameEvent {
  final String text;

  const MessageSent(this.text);

  @override
  List<Object?> get props => [text];
}

/// Freezes the solo/vs-AI clocks (turn timer and the AI's pending move) while
/// something modal, like a rewarded ad, is on screen. No-op in multiplayer.
class GamePaused extends GameEvent {
  const GamePaused();

  @override
  List<Object?> get props => [];
}

class GameResumed extends GameEvent {
  const GameResumed();

  @override
  List<Object?> get props => [];
}

class GameEnded extends GameEvent {
  const GameEnded();

  @override
  List<Object?> get props => [];
}

class ContinueRequested extends GameEvent {
  final String method; // 'ad' | 'coins'

  const ContinueRequested(this.method);

  @override
  List<Object?> get props => [method];
}

class AcceptDefeat extends GameEvent {
  const AcceptDefeat();

  @override
  List<Object?> get props => [];
}

// Internal — emitted by the turn timer (solo/AI only)
class GameTimerTicked extends GameEvent {
  const GameTimerTicked();

  @override
  List<Object?> get props => [];
}

// Internal — emitted by the continue-window countdown
class ContinueTimerTicked extends GameEvent {
  const ContinueTimerTicked();

  @override
  List<Object?> get props => [];
}

// Internal — emitted by the opponent continue-window countdown (multiplayer)
class OpponentContinueTimerTicked extends GameEvent {
  const OpponentContinueTimerTicked();

  @override
  List<Object?> get props => [];
}

// Internal — emitted when the AI opponent should play its turn (offline VS AI)
class AITurnStarted extends GameEvent {
  const AITurnStarted();

  @override
  List<Object?> get props => [];
}

// Internal — raw WebSocket event received from server (multiplayer)
class WsEventReceived extends GameEvent {
  final String type;
  final Map<String, dynamic> data;

  const WsEventReceived(this.type, this.data);

  @override
  List<Object?> get props => [type, data];
}
