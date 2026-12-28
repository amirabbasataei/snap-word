import 'package:equatable/equatable.dart';
import 'package:wordchain/features/game/data/game_constants.dart';

/// What the group room screens draw. Plain view models: the screens know
/// nothing about where they come from (fake states now, the room socket later).

enum PartyMode { race, elimination }

enum PartyRuleKind { reverse, skip, choose, plus }

/// One letter rule that is on in a room: it fires when an accepted word ends
/// with [letter].
class PartyRule extends Equatable {
  final PartyRuleKind kind;
  final String letter;

  const PartyRule(this.kind, this.letter);

  @override
  List<Object?> get props => [kind, letter];
}

class PartyPlayer extends Equatable {
  final String id;
  final String name;
  final String? avatarId;

  /// Race: the number still to go. Unused in elimination.
  final int count;

  /// Out of the game for good.
  final bool out;

  /// Plays for the server: «ربات ۱». Pays nothing and wins no coins.
  final bool bot;

  const PartyPlayer({
    required this.id,
    required this.name,
    this.avatarId,
    this.count = 0,
    this.out = false,
    this.bot = false,
  });

  @override
  List<Object?> get props => [id, name, avatarId, count, out, bot];
}

/// The thing that just happened, said under the chain.
enum PartyNoticeKind {
  reversed,
  skipped,
  chose,
  plusCount,
  plusLength,
  rejected,
  timeout,
  eliminated,
}

class PartyNotice extends Equatable {
  final PartyNoticeKind kind;

  /// The player it is about (skipped, chosen, penalised, out).
  final String? playerId;

  const PartyNotice(this.kind, {this.playerId});

  @override
  List<Object?> get props => [kind, playerId];
}

/// An accepted word whose letters fly to its player's number (race).
class PartyFlight extends Equatable {
  final int seq;
  final String word;
  final String toId;

  const PartyFlight({
    required this.seq,
    required this.word,
    required this.toId,
  });

  @override
  List<Object?> get props => [seq, word, toId];
}

/// A taunt or a message a player sent; [seq] tells two alike apart.
class PartyTaunt extends Equatable {
  final int seq;
  final String text;

  const PartyTaunt(this.seq, this.text);

  @override
  List<Object?> get props => [seq, text];
}

class PartyTableState extends Equatable {
  final PartyMode mode;

  /// In seat order going clockwise, **the local player first**.
  final List<PartyPlayer> players;
  final String currentId;
  final int round;
  final int secondsLeft;
  final int turnSeconds;
  final List<PartyRule> rules;

  /// The shared chain, oldest first (only the last few are drawn).
  final List<String> words;

  /// The letter the next word starts with; null before the first word.
  final String? nextLetter;
  final bool clockwise;
  final String? skippedId;

  /// Non-null while the current player is picking who goes next.
  final int? chooseSecondsLeft;

  /// Elimination «جریمه»: the next word needs at least this many letters.
  final int minLetters;
  final PartyNotice? notice;

  /// Race: the change just applied to a player's number (−6, +5).
  final Map<String, int> deltas;
  final PartyFlight? flight;

  /// The last taunt or message of each player.
  final Map<String, PartyTaunt> taunts;

  const PartyTableState({
    required this.mode,
    required this.players,
    required this.currentId,
    required this.round,
    required this.secondsLeft,
    required this.turnSeconds,
    this.rules = const [],
    this.words = const [],
    this.nextLetter,
    this.clockwise = true,
    this.skippedId,
    this.chooseSecondsLeft,
    this.minLetters = 0,
    this.notice,
    this.deltas = const {},
    this.flight,
    this.taunts = const {},
  });

  PartyPlayer get me => players.first;
  bool get isMyTurn => !me.out && currentId == me.id;
  bool get choosing => chooseSecondsLeft != null;

  PartyPlayer? player(String? id) {
    for (final p in players) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Who the chooser may pick: the others still in.
  bool canChoose(String id) =>
      choosing && isMyTurn && id != me.id && !(player(id)?.out ?? true);

  @override
  List<Object?> get props => [
    mode,
    players,
    currentId,
    round,
    secondsLeft,
    turnSeconds,
    rules,
    words,
    nextLetter,
    clockwise,
    skippedId,
    chooseSecondsLeft,
    minLetters,
    notice,
    deltas,
    flight,
    taunts,
  ];
}

/// The settings a creator picks (ROOMS_PLAN.md § 1.1).
class PartySettings extends Equatable {
  final PartyMode mode;
  final int seats;
  final bool private;
  final int fee;
  final int turnSeconds;
  final double dropSeconds;
  final int floorSeconds;

  /// Race only: the number everyone starts at.
  final int target;

  /// The letter of each rule, on or off.
  final Map<PartyRuleKind, String> letters;
  final Set<PartyRuleKind> enabled;

  const PartySettings({
    this.mode = PartyMode.race,
    this.seats = GameConstants.partyDefaultSeats,
    this.private = false,
    this.fee = GameConstants.partyDefaultFee,
    this.turnSeconds = GameConstants.partyTurnSecDefault,
    this.dropSeconds = GameConstants.partyDropDefault,
    this.floorSeconds = GameConstants.partyFloorSecDefault,
    this.target = GameConstants.partyTargetDefault,
    this.letters = const {
      PartyRuleKind.reverse: 'ق',
      PartyRuleKind.skip: 'ش',
      PartyRuleKind.choose: 'ک',
      PartyRuleKind.plus: 'ف',
    },
    this.enabled = const {
      PartyRuleKind.reverse,
      PartyRuleKind.skip,
      PartyRuleKind.choose,
    },
  });

  /// The rules that are on, in a fixed order.
  List<PartyRule> get rules => [
    for (final kind in PartyRuleKind.values)
      if (enabled.contains(kind)) PartyRule(kind, letters[kind]!),
  ];

  /// Letters taken by the *other* rules that are on: each needs its own.
  Set<String> takenBesides(PartyRuleKind kind) => {
    for (final other in enabled)
      if (other != kind) letters[other]!,
  };

  /// Switches [kind], moving it to a free letter of [pool] if another rule took
  /// its own.
  PartySettings toggle(
    PartyRuleKind kind, {
    List<String> pool = GameConstants.partyRuleLetters,
  }) {
    final next = {...enabled};
    if (!next.remove(kind)) next.add(kind);
    var newLetters = letters;
    final taken = takenBesides(kind);
    if (next.contains(kind) && taken.contains(letters[kind])) {
      newLetters = {
        ...letters,
        kind: pool.firstWhere((l) => !taken.contains(l)),
      };
    }
    return copyWith(enabled: next, letters: newLetters);
  }

  PartySettings copyWith({
    PartyMode? mode,
    int? seats,
    bool? private,
    int? fee,
    int? turnSeconds,
    double? dropSeconds,
    int? floorSeconds,
    int? target,
    Map<PartyRuleKind, String>? letters,
    Set<PartyRuleKind>? enabled,
  }) => PartySettings(
    mode: mode ?? this.mode,
    seats: seats ?? this.seats,
    private: private ?? this.private,
    fee: fee ?? this.fee,
    turnSeconds: turnSeconds ?? this.turnSeconds,
    dropSeconds: dropSeconds ?? this.dropSeconds,
    floorSeconds: floorSeconds ?? this.floorSeconds,
    target: target ?? this.target,
    letters: letters ?? this.letters,
    enabled: enabled ?? this.enabled,
  );

  @override
  List<Object?> get props => [
    mode,
    seats,
    private,
    fee,
    turnSeconds,
    dropSeconds,
    floorSeconds,
    target,
    letters,
    enabled,
  ];
}

/// One open public room of the list.
class PartyRoomSummary extends Equatable {
  final String id;
  final PartyMode mode;

  /// Seats taken by people; [bots] hold others, and give them up.
  final int taken;
  final int bots;
  final int seats;
  final int fee;
  final int turnSeconds;
  final List<PartyRule> rules;

  const PartyRoomSummary({
    required this.id,
    required this.mode,
    required this.taken,
    this.bots = 0,
    required this.seats,
    required this.fee,
    required this.turnSeconds,
    this.rules = const [],
  });

  @override
  List<Object?> get props => [
    id,
    mode,
    taken,
    bots,
    seats,
    fee,
    turnSeconds,
    rules,
  ];
}

/// A room before its game starts.
class PartyWaitingState extends Equatable {
  final PartySettings settings;

  /// In seat order going clockwise, the local player first.
  final List<PartyPlayer> players;
  final String hostId;

  /// Private rooms only.
  final String? code;

  /// The room is full and starts by itself in this many seconds.
  final int? startsIn;

  const PartyWaitingState({
    required this.settings,
    required this.players,
    required this.hostId,
    this.code,
    this.startsIn,
  });

  bool get isHost => players.first.id == hostId;
  bool get canStart => players.length >= GameConstants.partyMinSeats;
  int get bots => players.where((p) => p.bot).length;
  bool get hasFreeSeat => players.length < settings.seats;

  /// Somebody else can still come: a bot gives its seat to a person.
  bool get hasRoom => players.length - bots < settings.seats;

  /// Alone with bots the game is free, whatever the room's fee.
  int get feeNow => partyFeeNow(settings.fee, players);

  @override
  List<Object?> get props => [settings, players, hostId, code, startsIn];
}

/// What each person pays when a room of [players] starts (`feeFor` on the
/// server): nothing for somebody alone with bots.
int partyFeeNow(int fee, Iterable<PartyPlayer> players) {
  final bots = players.where((p) => p.bot).length;
  return bots > 0 && players.length - bots == 1 ? 0 : fee;
}

class PartyPlacing extends Equatable {
  final PartyPlayer player;
  final int place;
  final int payout;

  const PartyPlacing({
    required this.player,
    required this.place,
    this.payout = 0,
  });

  @override
  List<Object?> get props => [player, place, payout];
}

class PartyResult extends Equatable {
  final PartyMode mode;
  final String myId;
  final int fee;

  /// Best first.
  final List<PartyPlacing> placings;

  const PartyResult({
    required this.mode,
    required this.myId,
    required this.fee,
    required this.placings,
  });

  PartyPlacing get mine => placings.firstWhere((p) => p.player.id == myId);

  @override
  List<Object?> get props => [mode, myId, fee, placings];
}
