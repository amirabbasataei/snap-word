import 'package:equatable/equatable.dart';
import 'package:wordchain/features/party/data/party_models.dart';

/// The JSON of the group rooms: what `internal/party/messages.go` sends on the
/// room socket and `service.PartyService` answers over REST. Field names are the
/// server's.

/// Socket `error` code: this account opened the room's socket somewhere else.
/// The connection is closed for good.
const partyReplaced = 'replaced';

enum PartyStatus { waiting, active, finished }

/// Why a player is out of a game for good.
enum PartyOutReason { timeout, left, afk }

PartyOutReason? _outReason(Object? raw) =>
    PartyOutReason.values.asNameMap()[raw];

/// A room to go to: create, every join and `GET /rooms/mine`.
class PartyRoomRef extends Equatable {
  final String roomId;
  final String code;
  final PartyStatus status;

  const PartyRoomRef({
    required this.roomId,
    required this.code,
    this.status = PartyStatus.waiting,
  });

  factory PartyRoomRef.fromJson(Map<String, dynamic> j) => PartyRoomRef(
    roomId: j['room_id'] as String,
    code: j['code'] as String,
    status: PartyStatus.values.byName(j['status'] as String),
  );

  @override
  List<Object?> get props => [roomId, code, status];
}

/// `GET /rooms`.
class PartyRoomList extends Equatable {
  final List<PartyRoomSummary> rooms;
  final String? myRoomId;

  const PartyRoomList({required this.rooms, this.myRoomId});

  factory PartyRoomList.fromJson(Map<String, dynamic> j) => PartyRoomList(
    rooms: [
      for (final r in j['rooms'] as List)
        partyRoomSummaryFromJson(r as Map<String, dynamic>),
    ],
    myRoomId: j['my_room_id'] as String?,
  );

  @override
  List<Object?> get props => [rooms, myRoomId];
}

PartyRoomSummary partyRoomSummaryFromJson(Map<String, dynamic> j) =>
    PartyRoomSummary(
      id: j['room_id'] as String,
      mode: PartyMode.values.byName(j['mode'] as String),
      taken: j['taken'] as int,
      bots: j['bots'] as int? ?? 0,
      seats: j['seats'] as int,
      fee: j['fee'] as int,
      turnSeconds: j['turn_sec'] as int,
      rules: _rules(j['rules']).entries
          .map((e) => PartyRule(e.key, e.value))
          .toList(growable: false),
    );

/// The rules that are on, in [PartyRuleKind] order. A rule this build does not
/// know is left out.
Map<PartyRuleKind, String> _rules(Object? raw) {
  final map = (raw as Map<String, dynamic>?) ?? const {};
  return {
    for (final kind in PartyRuleKind.values)
      if (map[kind.name] is String) kind: map[kind.name] as String,
  };
}

PartySettings partySettingsFromJson(
  Map<String, dynamic> j, {
  required bool private,
}) {
  final on = _rules(j['rules']);
  return PartySettings(
    mode: PartyMode.values.byName(j['mode'] as String),
    seats: j['seats'] as int,
    private: private,
    fee: j['fee'] as int,
    turnSeconds: j['turn_sec'] as int,
    dropSeconds: (j['drop_ms'] as int) / 1000,
    floorSeconds: j['floor_sec'] as int,
    target: j['target'] as int,
    letters: {...const PartySettings().letters, ...on},
    enabled: on.keys.toSet(),
  );
}

/// The body of `POST /rooms`. `rules` is always sent: `{}` means none, while
/// leaving it out would mean the server's defaults.
Map<String, dynamic> partySettingsToJson(PartySettings s) => {
  'mode': s.mode.name,
  'visibility': s.private ? 'private' : 'public',
  'seats': s.seats,
  'fee': s.fee,
  'turn_sec': s.turnSeconds,
  'drop_ms': (s.dropSeconds * 1000).round(),
  'floor_sec': s.floorSeconds,
  'target': s.target,
  'rules': {for (final r in s.rules) r.kind.name: r.letter},
};

/// One seat of a room snapshot.
class PartySeatInfo extends Equatable {
  final String id;
  final String name;
  final String? avatarId;
  final bool premium;
  final int seat;
  final bool connected;

  /// Race: the number still to go; 0 in elimination.
  final int count;

  /// Null while still in.
  final PartyOutReason? out;
  final bool bot;

  const PartySeatInfo({
    required this.id,
    required this.name,
    this.avatarId,
    this.premium = false,
    this.seat = 0,
    this.connected = true,
    this.count = 0,
    this.out,
    this.bot = false,
  });

  factory PartySeatInfo.fromJson(Map<String, dynamic> j) => PartySeatInfo(
    id: j['player_id'] as String,
    name: j['username'] as String? ?? '',
    avatarId: j['avatar_id'] as String?,
    premium: j['premium'] as bool? ?? false,
    seat: j['seat'] as int? ?? 0,
    connected: j['connected'] as bool? ?? false,
    count: j['count'] as int? ?? 0,
    out: _outReason(j['out']),
    // The bot's level; absent for a person.
    bot: j['bot'] != null,
  );

  PartyPlayer get player => PartyPlayer(
    id: id,
    name: name,
    avatarId: avatarId,
    count: count,
    out: out != null,
    bot: bot,
  );

  PartySeatInfo copyWith({int? count, PartyOutReason? out}) => PartySeatInfo(
    id: id,
    name: name,
    avatarId: avatarId,
    premium: premium,
    seat: seat,
    connected: connected,
    count: count ?? this.count,
    out: out ?? this.out,
    bot: bot,
  );

  @override
  List<Object?> get props => [
    id,
    name,
    avatarId,
    premium,
    seat,
    connected,
    count,
    out,
    bot,
  ];
}

class PartyChainWord extends Equatable {
  final String playerId;
  final String word;

  const PartyChainWord(this.playerId, this.word);

  @override
  List<Object?> get props => [playerId, word];
}

/// One player's result; [place] 0 = out of the ranking (a race leaver).
class PartyStanding extends Equatable {
  final String playerId;
  final int place;
  final int payout;

  const PartyStanding(this.playerId, this.place, this.payout);

  @override
  List<Object?> get props => [playerId, place, payout];
}

List<PartyChainWord> _chain(Object? raw) => [
  for (final w in (raw as List?) ?? const [])
    PartyChainWord(
      (w as Map<String, dynamic>)['player_id'] as String,
      w['word'] as String,
    ),
];

List<PartyStanding> _places(Object? raw) => [
  for (final p in (raw as List?) ?? const [])
    PartyStanding(
      (p as Map<String, dynamic>)['player_id'] as String,
      p['place'] as int,
      p['payout'] as int,
    ),
];

/// The running (or just finished) game of a snapshot.
class PartyGameSnapshot extends Equatable {
  final bool clockwise;

  /// Empty once over.
  final String currentId;
  final int round;

  /// The length of the current window, and what is left of it.
  final int turnMs;
  final int deadlineMs;
  final String? nextLetter;
  final int minLetters;
  final bool choosing;
  final List<PartyChainWord> chain;

  /// Once over, best first.
  final List<PartyStanding> places;

  const PartyGameSnapshot({
    this.clockwise = true,
    this.currentId = '',
    this.round = 1,
    this.turnMs = 0,
    this.deadlineMs = 0,
    this.nextLetter,
    this.minLetters = 0,
    this.choosing = false,
    this.chain = const [],
    this.places = const [],
  });

  factory PartyGameSnapshot.fromJson(Map<String, dynamic> j) =>
      PartyGameSnapshot(
        clockwise: j['direction'] != 'ccw',
        currentId: j['current_player'] as String? ?? '',
        round: j['round'] as int,
        turnMs: j['turn_ms'] as int,
        deadlineMs: j['deadline_ms'] as int,
        nextLetter: j['next_letter'] as String?,
        minLetters: j['min_letters'] as int? ?? 0,
        choosing: j['choosing'] as bool? ?? false,
        chain: _chain(j['chain']),
        places: _places(j['places']),
      );

  @override
  List<Object?> get props => [
    clockwise,
    currentId,
    round,
    turnMs,
    deadlineMs,
    nextLetter,
    minLetters,
    choosing,
    chain,
    places,
  ];
}

/// `state` of `room_state` and `game_start`: the whole room.
class PartyRoomSnapshot extends Equatable {
  final String roomId;
  final String code;
  final PartyStatus status;
  final PartySettings settings;

  /// Who may start.
  final String hostId;

  /// In join order while waiting, in turn order (clockwise) once a game exists.
  final List<PartySeatInfo> players;
  final int pot;

  /// The full room starts by itself in this long; 0 = no countdown.
  final int startInMs;
  final PartyGameSnapshot? game;

  const PartyRoomSnapshot({
    required this.roomId,
    required this.code,
    required this.status,
    required this.settings,
    required this.hostId,
    this.players = const [],
    this.pot = 0,
    this.startInMs = 0,
    this.game,
  });

  factory PartyRoomSnapshot.fromJson(Map<String, dynamic> j) =>
      PartyRoomSnapshot(
        roomId: j['room_id'] as String,
        code: j['code'] as String,
        status: PartyStatus.values.byName(j['status'] as String),
        settings: partySettingsFromJson(
          j['settings'] as Map<String, dynamic>,
          private: j['visibility'] == 'private',
        ),
        hostId: j['host_id'] as String,
        players: [
          for (final p in j['players'] as List)
            PartySeatInfo.fromJson(p as Map<String, dynamic>),
        ],
        pot: j['pot'] as int? ?? 0,
        startInMs: j['start_in_ms'] as int? ?? 0,
        game:
            j['game'] == null
                ? null
                : PartyGameSnapshot.fromJson(j['game'] as Map<String, dynamic>),
      );

  bool has(String playerId) => players.any((p) => p.id == playerId);

  @override
  List<Object?> get props => [
    roomId,
    code,
    status,
    settings,
    hostId,
    players,
    pot,
    startInMs,
    game,
  ];
}

/// A server → client message of the room socket.
sealed class PartyServerEvent {
  const PartyServerEvent();

  /// Null for a type this build does not know. Throws on a malformed one.
  static PartyServerEvent? parse(Map<String, dynamic> j) {
    String text(String key) => j[key] as String? ?? '';
    int number(String key) => j[key] as int? ?? 0;
    PartyRoomSnapshot state() =>
        PartyRoomSnapshot.fromJson(j['state'] as Map<String, dynamic>);

    switch (j['type']) {
      case 'room_state':
        return PartyRoomStateEvent(state());
      case 'game_start':
        return PartyGameStartEvent(state());
      case 'turn':
        return PartyTurnEvent(
          playerId: text('player_id'),
          durationMs: number('deadline_ms'),
          round: number('round'),
          nextLetter: j['next_letter'] as String?,
          minLetters: number('min_letters'),
        );
      case 'word_accepted':
        return PartyWordAcceptedEvent(
          playerId: text('player_id'),
          word: text('word'),
          count: j['count'] as int?,
        );
      case 'word_rejected':
        return PartyWordRejectedEvent(
          playerId: text('player_id'),
          reason: text('reason'),
        );
      case 'rule_fired':
        final rule = PartyRuleKind.values.asNameMap()[j['rule']];
        if (rule == null) return null;
        return PartyRuleFiredEvent(
          rule: rule,
          by: text('by'),
          targetId: text('target'),
          clockwise: j['direction'] != 'ccw',
          penalty: number('penalty'),
          count: j['count'] as int?,
          minLetters: number('min_letters'),
        );
      case 'choose_window':
        return PartyChooseWindowEvent(
          playerId: text('player_id'),
          durationMs: number('deadline_ms'),
        );
      case 'timeout':
        return PartyTimeoutEvent(
          playerId: text('player_id'),
          penalty: number('penalty'),
          count: j['count'] as int?,
        );
      case 'player_out':
        return PartyPlayerOutEvent(
          playerId: text('player_id'),
          reason: _outReason(j['reason']) ?? PartyOutReason.left,
        );
      case 'timer_update':
        return PartyTimerEvent(
          playerId: text('player_id'),
          remainingMs: number('remaining_ms'),
        );
      case 'game_over':
        return PartyGameOverEvent(
          places: _places(j['places']),
          chain: _chain(j['chain']),
        );
      case 'room_closed':
        return PartyRoomClosedEvent(text('reason'));
      case 'error':
        return PartyErrorEvent(text('code'));
      case 'taunt':
        return PartyTauntEvent(
          playerId: text('player_id'),
          tauntId: text('taunt'),
          text: text('text'),
        );
      case 'taunt_rejected':
        return PartyTauntRejectedEvent(text('reason'));
      case 'pong':
        return const PartyPongEvent();
    }
    return null;
  }
}

final class PartyRoomStateEvent extends PartyServerEvent {
  final PartyRoomSnapshot state;
  const PartyRoomStateEvent(this.state);
}

final class PartyGameStartEvent extends PartyServerEvent {
  final PartyRoomSnapshot state;
  const PartyGameStartEvent(this.state);
}

final class PartyTurnEvent extends PartyServerEvent {
  final String playerId;
  final int durationMs;
  final int round;
  final String? nextLetter;
  final int minLetters;

  const PartyTurnEvent({
    required this.playerId,
    required this.durationMs,
    required this.round,
    this.nextLetter,
    this.minLetters = 0,
  });
}

final class PartyWordAcceptedEvent extends PartyServerEvent {
  final String playerId;
  final String word;

  /// Race only.
  final int? count;

  const PartyWordAcceptedEvent({
    required this.playerId,
    required this.word,
    this.count,
  });
}

final class PartyWordRejectedEvent extends PartyServerEvent {
  final String playerId;
  final String reason;

  const PartyWordRejectedEvent({required this.playerId, required this.reason});
}

final class PartyRuleFiredEvent extends PartyServerEvent {
  final PartyRuleKind rule;
  final String by;
  final String targetId;
  final bool clockwise;

  /// Race «جریمه»: what was added and the target's new number.
  final int penalty;
  final int? count;

  /// Elimination «جریمه»: the next word's minimum length.
  final int minLetters;

  const PartyRuleFiredEvent({
    required this.rule,
    required this.by,
    required this.targetId,
    this.clockwise = true,
    this.penalty = 0,
    this.count,
    this.minLetters = 0,
  });
}

final class PartyChooseWindowEvent extends PartyServerEvent {
  final String playerId;
  final int durationMs;

  const PartyChooseWindowEvent({
    required this.playerId,
    required this.durationMs,
  });
}

final class PartyTimeoutEvent extends PartyServerEvent {
  final String playerId;
  final int penalty;
  final int? count;

  const PartyTimeoutEvent({
    required this.playerId,
    required this.penalty,
    this.count,
  });
}

final class PartyPlayerOutEvent extends PartyServerEvent {
  final String playerId;
  final PartyOutReason reason;

  const PartyPlayerOutEvent({required this.playerId, required this.reason});
}

final class PartyTimerEvent extends PartyServerEvent {
  final String playerId;
  final int remainingMs;

  const PartyTimerEvent({required this.playerId, required this.remainingMs});
}

final class PartyGameOverEvent extends PartyServerEvent {
  final List<PartyStanding> places;
  final List<PartyChainWord> chain;

  const PartyGameOverEvent({required this.places, this.chain = const []});
}

final class PartyRoomClosedEvent extends PartyServerEvent {
  final String reason;
  const PartyRoomClosedEvent(this.reason);
}

final class PartyErrorEvent extends PartyServerEvent {
  final String code;
  const PartyErrorEvent(this.code);
}

final class PartyTauntEvent extends PartyServerEvent {
  final String playerId;
  final String tauntId;
  final String text;

  const PartyTauntEvent({
    required this.playerId,
    required this.tauntId,
    required this.text,
  });
}

final class PartyTauntRejectedEvent extends PartyServerEvent {
  final String reason;
  const PartyTauntRejectedEvent(this.reason);
}

final class PartyPongEvent extends PartyServerEvent {
  const PartyPongEvent();
}
