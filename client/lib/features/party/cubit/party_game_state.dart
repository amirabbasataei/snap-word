import 'package:equatable/equatable.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_rules.dart';
import 'package:wordchain/features/party/data/party_socket.dart';

enum PartyGamePhase {
  /// No snapshot yet.
  connecting,

  /// The game is on. An eliminated player stays here and watches.
  playing,

  /// The result screen.
  finished,

  /// The room is waiting and the player has a seat: open the waiting room.
  waitingRoom,

  /// The server took the player out of the game (gone too long, or idle).
  removed,

  /// The player left.
  left,

  /// The room closed with no result to show.
  closed,
}

/// Something to say once; [seq] tells two alike apart.
class PartySignal extends Equatable {
  final int seq;
  final String code;

  /// Who it is from or about.
  final String playerId;
  final String text;

  const PartySignal({
    required this.seq,
    required this.code,
    this.playerId = '',
    this.text = '',
  });

  @override
  List<Object?> get props => [seq, code, playerId, text];
}

class PartyGameState extends Equatable {
  final String myId;
  final PartyGamePhase phase;
  final PartyLink link;
  final PartySettings? settings;

  /// In turn order going clockwise.
  final List<PartySeatInfo> players;
  final String hostId;
  final int pot;

  /// Whose turn (or pick) it is; empty once over.
  final String currentId;
  final int round;
  final int turnSeconds;
  final int secondsLeft;
  final bool clockwise;
  final List<PartyChainWord> chain;
  final String? nextLetter;
  final int minLetters;
  final int? chooseSecondsLeft;
  final String? skippedId;
  final PartyNotice? notice;
  final Map<String, int> deltas;
  final PartyFlight? flight;
  final PartyResult? result;

  /// Set once the room is gone; a result stays on screen, without a rematch.
  final String? closedReason;

  /// Somebody asked for a rematch: the room is waiting again.
  final bool rematchOpen;

  /// The local player's last rejected word (`code` = the reason).
  final PartySignal? rejection;
  final PartySignal? taunt;

  /// The last [taunt] of each player, by player id.
  final Map<String, PartyTaunt> taunts;
  final PartySignal? tauntRejection;

  /// A socket `error` (`code`, `text` = the Persian message).
  final PartySignal? error;

  /// Counts signals and flights.
  final int seq;

  const PartyGameState({
    required this.myId,
    this.phase = PartyGamePhase.connecting,
    this.link = PartyLink.idle,
    this.settings,
    this.players = const [],
    this.hostId = '',
    this.pot = 0,
    this.currentId = '',
    this.round = 1,
    this.turnSeconds = 0,
    this.secondsLeft = 0,
    this.clockwise = true,
    this.chain = const [],
    this.nextLetter,
    this.minLetters = 0,
    this.chooseSecondsLeft,
    this.skippedId,
    this.notice,
    this.deltas = const {},
    this.flight,
    this.result,
    this.closedReason,
    this.rematchOpen = false,
    this.rejection,
    this.taunt,
    this.taunts = const {},
    this.tauntRejection,
    this.error,
    this.seq = 0,
  });

  PartySeatInfo? player(String id) {
    for (final p in players) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// What the game screen draws, the local player first; null until the first
  /// snapshot.
  PartyTableState? get table {
    final s = settings;
    final mine = players.indexWhere((p) => p.id == myId);
    if (s == null || mine < 0) return null;
    return PartyTableState(
      mode: s.mode,
      players: [
        for (var i = 0; i < players.length; i++)
          players[(mine + i) % players.length].player,
      ],
      currentId: currentId,
      round: round,
      secondsLeft: secondsLeft,
      turnSeconds: turnSeconds,
      rules: s.rules,
      words: [for (final w in chain) w.word],
      nextLetter: nextLetter,
      clockwise: clockwise,
      skippedId: skippedId,
      chooseSecondsLeft: chooseSecondsLeft,
      minLetters: minLetters,
      notice: notice,
      deltas: deltas,
      flight: flight,
      taunts: taunts,
    );
  }

  /// The nullable fields that come and go take a getter, so they can be cleared.
  PartyGameState copyWith({
    PartyGamePhase? phase,
    PartyLink? link,
    PartySettings? settings,
    List<PartySeatInfo>? players,
    String? hostId,
    int? pot,
    String? currentId,
    int? round,
    int? turnSeconds,
    int? secondsLeft,
    bool? clockwise,
    List<PartyChainWord>? chain,
    String? Function()? nextLetter,
    int? minLetters,
    int? Function()? chooseSecondsLeft,
    String? Function()? skippedId,
    PartyNotice? Function()? notice,
    Map<String, int>? deltas,
    PartyFlight? Function()? flight,
    PartyResult? Function()? result,
    String? closedReason,
    bool? rematchOpen,
    PartySignal? Function()? rejection,
    PartySignal? taunt,
    Map<String, PartyTaunt>? taunts,
    PartySignal? tauntRejection,
    PartySignal? error,
    int? seq,
  }) => PartyGameState(
    myId: myId,
    phase: phase ?? this.phase,
    link: link ?? this.link,
    settings: settings ?? this.settings,
    players: players ?? this.players,
    hostId: hostId ?? this.hostId,
    pot: pot ?? this.pot,
    currentId: currentId ?? this.currentId,
    round: round ?? this.round,
    turnSeconds: turnSeconds ?? this.turnSeconds,
    secondsLeft: secondsLeft ?? this.secondsLeft,
    clockwise: clockwise ?? this.clockwise,
    chain: chain ?? this.chain,
    nextLetter: nextLetter == null ? this.nextLetter : nextLetter(),
    minLetters: minLetters ?? this.minLetters,
    chooseSecondsLeft:
        chooseSecondsLeft == null
            ? this.chooseSecondsLeft
            : chooseSecondsLeft(),
    skippedId: skippedId == null ? this.skippedId : skippedId(),
    notice: notice == null ? this.notice : notice(),
    deltas: deltas ?? this.deltas,
    flight: flight == null ? this.flight : flight(),
    result: result == null ? this.result : result(),
    closedReason: closedReason ?? this.closedReason,
    rematchOpen: rematchOpen ?? this.rematchOpen,
    rejection: rejection == null ? this.rejection : rejection(),
    taunt: taunt ?? this.taunt,
    taunts: taunts ?? this.taunts,
    tauntRejection: tauntRejection ?? this.tauntRejection,
    error: error ?? this.error,
    seq: seq ?? this.seq,
  );

  @override
  List<Object?> get props => [
    myId,
    phase,
    link,
    settings,
    players,
    hostId,
    pot,
    currentId,
    round,
    turnSeconds,
    secondsLeft,
    clockwise,
    chain,
    nextLetter,
    minLetters,
    chooseSecondsLeft,
    skippedId,
    notice,
    deltas,
    flight,
    result,
    closedReason,
    rematchOpen,
    rejection,
    taunt,
    taunts,
    tauntRejection,
    error,
    seq,
  ];
}

/// The game is the server's: this only folds its messages into what is shown.
/// Pure: no clock, no timers (the server sends `timer_update`).
PartyGameState reducePartyGame(PartyGameState s, PartyServerEvent event) {
  switch (event) {
    case PartyRoomStateEvent(state: final room):
      if (room.status == PartyStatus.waiting) return _waitingAgain(s, room);
      return _snapshot(s, room);

    case PartyGameStartEvent(state: final room):
      return _snapshot(
        PartyGameState(myId: s.myId, link: s.link, seq: s.seq),
        room,
      );

    case PartyTurnEvent():
      final seconds = PartyRules.seconds(event.durationMs);
      return s.copyWith(
        currentId: event.playerId,
        round: event.round,
        turnSeconds: seconds,
        secondsLeft: seconds,
        nextLetter: () => event.nextLetter,
        minLetters: event.minLetters,
        chooseSecondsLeft: () => null,
      );

    case PartyTimerEvent():
      final seconds = PartyRules.seconds(event.remainingMs);
      return s.copyWith(
        currentId: event.playerId,
        secondsLeft: seconds,
        chooseSecondsLeft:
            s.chooseSecondsLeft == null ? null : () => seconds,
      );

    case PartyWordAcceptedEvent():
      final before = s.player(event.playerId)?.count;
      final count = event.count;
      final seq = s.seq + 1;
      return s.copyWith(
        chain: [...s.chain, PartyChainWord(event.playerId, event.word)],
        nextLetter: () => PartyRules.lastLetter(event.word),
        players: _count(s.players, event.playerId, count),
        deltas:
            count == null || before == null
                ? const {}
                : {event.playerId: count - before},
        flight:
            () => PartyFlight(
              seq: seq,
              word: event.word,
              toId: event.playerId,
            ),
        notice: () => null,
        skippedId: () => null,
        rejection: () => null,
        chooseSecondsLeft: () => null,
        seq: seq,
      );

    case PartyWordRejectedEvent():
      final seq = s.seq + 1;
      return s.copyWith(
        notice:
            () => PartyNotice(
              PartyNoticeKind.rejected,
              playerId: event.playerId,
            ),
        rejection:
            event.playerId != s.myId
                ? null
                : () => PartySignal(
                  seq: seq,
                  code: event.reason,
                  playerId: event.playerId,
                ),
        seq: seq,
      );

    case PartyRuleFiredEvent():
      return _rule(s, event);

    case PartyChooseWindowEvent():
      final seconds = PartyRules.seconds(event.durationMs);
      return s.copyWith(
        currentId: event.playerId,
        secondsLeft: seconds,
        chooseSecondsLeft: () => seconds,
      );

    case PartyTimeoutEvent():
      return s.copyWith(
        players: _count(s.players, event.playerId, event.count),
        deltas: {event.playerId: event.penalty},
        notice:
            () => PartyNotice(
              PartyNoticeKind.timeout,
              playerId: event.playerId,
            ),
        skippedId: () => null,
      );

    case PartyPlayerOutEvent():
      // Running out of time eliminates but leaves the player watching; leaving
      // and idling also give up the seat.
      final removed =
          event.playerId == s.myId && event.reason != PartyOutReason.timeout;
      return s.copyWith(
        phase: removed ? PartyGamePhase.removed : null,
        players: [
          for (final p in s.players)
            p.id == event.playerId ? p.copyWith(out: event.reason) : p,
        ],
        notice:
            () => PartyNotice(
              PartyNoticeKind.eliminated,
              playerId: event.playerId,
            ),
        skippedId: () => null,
      );

    case PartyGameOverEvent():
      return s.copyWith(
        phase: PartyGamePhase.finished,
        currentId: '',
        chain: event.chain.isEmpty ? null : event.chain,
        chooseSecondsLeft: () => null,
        result: () => _result(s, event.places),
      );

    case PartyRoomClosedEvent():
      // A result, and why the player is out, both outlive the room.
      final keep =
          s.phase == PartyGamePhase.finished ||
          s.phase == PartyGamePhase.removed ||
          s.phase == PartyGamePhase.left;
      return s.copyWith(
        phase: keep ? null : PartyGamePhase.closed,
        closedReason: event.reason,
      );

    case PartyErrorEvent():
      // Played on somewhere else now: like a closed room, a result stays.
      if (event.code == partyReplaced) {
        return reducePartyGame(s, const PartyRoomClosedEvent(partyReplaced));
      }
      final seq = s.seq + 1;
      return s.copyWith(
        error: PartySignal(
          seq: seq,
          code: event.code,
          text: errorMessageFor(event.code),
        ),
        seq: seq,
      );

    case PartyTauntEvent(tauntId: GameConstants.customMessageId)
        when !PlatformFeatures.typedMessages:
      return s;

    case PartyTauntEvent():
      final seq = s.seq + 1;
      return s.copyWith(
        taunt: PartySignal(
          seq: seq,
          code: event.tauntId,
          playerId: event.playerId,
          text: event.text,
        ),
        taunts: {...s.taunts, event.playerId: PartyTaunt(seq, event.text)},
        seq: seq,
      );

    case PartyTauntRejectedEvent():
      final seq = s.seq + 1;
      return s.copyWith(
        tauntRejection: PartySignal(seq: seq, code: event.reason),
        seq: seq,
      );

    case PartyPongEvent():
      return s;
  }
}

PartyGameState _waitingAgain(PartyGameState s, PartyRoomSnapshot room) {
  final seated = room.has(s.myId);
  // Still on the result screen: keep it, a rematch is being gathered.
  if (s.result != null && !seated) return s.copyWith(rematchOpen: true);
  return s.copyWith(
    phase: PartyGamePhase.waitingRoom,
    settings: s.settings ?? room.settings,
    hostId: room.hostId,
    rematchOpen: true,
  );
}

/// An active or finished room in full (game start, reconnect, resume).
PartyGameState _snapshot(PartyGameState s, PartyRoomSnapshot room) {
  final game = room.game;
  if (game == null) return s;
  final finished = room.status == PartyStatus.finished;
  final secondsLeft = PartyRules.seconds(game.deadlineMs);
  final next = s.copyWith(
    phase: finished ? PartyGamePhase.finished : PartyGamePhase.playing,
    settings: room.settings,
    players: room.players,
    hostId: room.hostId,
    pot: room.pot,
    currentId: game.currentId,
    round: game.round,
    // During a pick the window is the pick's: the round's turn timer is worked
    // out for the seat's clock.
    turnSeconds: PartyRules.seconds(
      game.choosing
          ? PartyRules.turnMs(room.settings, game.round)
          : game.turnMs,
    ),
    secondsLeft: secondsLeft,
    clockwise: game.clockwise,
    chain: game.chain,
    nextLetter: () => game.nextLetter,
    minLetters: game.minLetters,
    chooseSecondsLeft: () => game.choosing ? secondsLeft : null,
    skippedId: () => null,
    notice: () => null,
    deltas: const {},
    flight: () => null,
    rematchOpen: false,
  );
  if (!finished) return next;
  return next.copyWith(result: () => _result(next, game.places));
}

PartyGameState _rule(PartyGameState s, PartyRuleFiredEvent e) {
  final base = s.copyWith(clockwise: e.clockwise);
  PartyNotice notice(PartyNoticeKind kind) =>
      PartyNotice(kind, playerId: e.targetId);
  switch (e.rule) {
    case PartyRuleKind.reverse:
      return base.copyWith(
        notice: () => const PartyNotice(PartyNoticeKind.reversed),
      );
    case PartyRuleKind.skip:
      return base.copyWith(
        skippedId: () => e.targetId,
        notice: () => notice(PartyNoticeKind.skipped),
      );
    case PartyRuleKind.choose:
      return base.copyWith(
        chooseSecondsLeft: () => null,
        notice: () => notice(PartyNoticeKind.chose),
      );
    case PartyRuleKind.plus:
      if (e.penalty > 0) {
        return base.copyWith(
          players: _count(s.players, e.targetId, e.count),
          deltas: {...s.deltas, e.targetId: e.penalty},
          notice: () => notice(PartyNoticeKind.plusCount),
        );
      }
      return base.copyWith(
        minLetters: e.minLetters,
        notice: () => notice(PartyNoticeKind.plusLength),
      );
  }
}

List<PartySeatInfo> _count(List<PartySeatInfo> players, String id, int? count) =>
    count == null
        ? players
        : [
          for (final p in players) p.id == id ? p.copyWith(count: count) : p,
        ];

PartyResult? _result(PartyGameState s, List<PartyStanding> places) {
  final settings = s.settings;
  if (settings == null) return null;
  return PartyResult(
    mode: settings.mode,
    myId: s.myId,
    fee: partyFeeNow(settings.fee, s.players.map((p) => p.player)),
    placings: [
      for (final p in places)
        PartyPlacing(
          player:
              s.player(p.playerId)?.player ??
              PartyPlayer(id: p.playerId, name: ''),
          place: p.place,
          payout: p.payout,
        ),
    ],
  );
}
