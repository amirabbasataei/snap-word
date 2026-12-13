import 'package:equatable/equatable.dart';

/// Domain models of «تورنمنت» (a single-elimination night for 4 to 256
/// players; canvas pages 21a–21k draw the 16-player one). Pure data: no
/// colours, no Persian copy, no widgets. The mock repository and the real
/// backend both produce exactly these.

/// Avatar colour. Assigned by the server so every client draws a player the
/// same way (each player gets one of the four accents).
enum TournamentTint { indigo, coral, teal, amber }

enum TournamentRoundStatus { upcoming, live, done }

enum TournamentPrizeTier { champion, finalist, semiFinalist }

/// One round of the night: how many players are still in (which names it), when
/// it opens and how many duels it holds.
class TournamentRoundInfo extends Equatable {
  final int size;
  final DateTime startsAt;
  final int matchCount;

  const TournamentRoundInfo({
    required this.size,
    required this.startsAt,
    required this.matchCount,
  });

  @override
  List<Object?> get props => [size, startsAt, matchCount];
}

/// What a tier wins. Every part is optional except the coins.
class TournamentPrize extends Equatable {
  final TournamentPrizeTier tier;
  final int coins;

  /// Internet data package in GB (champion only today), e.g. 30.
  final int? dataGb;

  /// Whether the tier also earns the «تورنمنت» badge.
  final bool badge;

  const TournamentPrize({
    required this.tier,
    required this.coins,
    this.dataGb,
    this.badge = false,
  });

  @override
  List<Object?> get props => [tier, coins, dataGb, badge];
}

/// A tournament night as announced: shared by the registration page, the bracket
/// and (later) the Home module.
class TournamentEdition extends Equatable {
  final String id;
  final String title;
  final DateTime startsAt;
  final int capacity;
  final int roundMinutes;
  final int noShowMinutes;
  final int reminderMinutesBefore;

  /// The draw is made this long before the first round.
  final int drawMinutesBefore;
  final bool freeEntry;
  final List<TournamentRoundInfo> rounds;
  final List<TournamentPrize> prizes;

  const TournamentEdition({
    required this.id,
    required this.title,
    required this.startsAt,
    required this.capacity,
    required this.roundMinutes,
    required this.noShowMinutes,
    required this.reminderMinutesBefore,
    required this.drawMinutesBefore,
    required this.freeEntry,
    required this.rounds,
    required this.prizes,
  });

  int get roundCount => rounds.length;

  @override
  List<Object?> get props => [
    id,
    title,
    startsAt,
    capacity,
    roundMinutes,
    noShowMinutes,
    reminderMinutesBefore,
    drawMinutesBefore,
    freeEntry,
    rounds,
    prizes,
  ];
}

// ─── Registration (21a–21e) ───────────────────────────────────────────────

enum TournamentRegistrationStatus {
  /// Seats left, the player is not in.
  open,

  /// The player holds a seat.
  registered,

  /// All seats taken; a waiting list is open.
  full,

  /// The tournament already started: watch only.
  closed,

  /// Seats left, but the player's phone number is not verified (prizes are
  /// paid per verified number).
  needsVerification,

  /// The cup has an owner.
  finished,
}

/// A taken seat: its 1-based number and who sits there.
class TournamentSeat extends Equatable {
  final int number;
  final String initial;
  final TournamentTint tint;

  const TournamentSeat({
    required this.number,
    required this.initial,
    required this.tint,
  });

  @override
  List<Object?> get props => [number, initial, tint];
}

class TournamentRegistration extends Equatable {
  final TournamentEdition edition;
  final TournamentRegistrationStatus status;

  /// Taken seats only, in seat order.
  final List<TournamentSeat> seats;

  /// The player's own seat number (1-based) while [status] is `registered`.
  final int? mySeat;
  final int waitingCount;

  /// The player is on the waiting list of a full tournament (the canvas draws no
  /// state for this: the bar shows a note and a way out, see
  /// `TournamentRegistrationBar`).
  final bool onWaitingList;
  final bool reminderOn;

  /// While `closed`: the size of the round being played right now.
  final int? liveRound;

  /// Who took the cup, once it is over.
  final TournamentPlayer? champion;

  const TournamentRegistration({
    required this.edition,
    required this.status,
    required this.seats,
    this.mySeat,
    this.waitingCount = 0,
    this.onWaitingList = false,
    this.reminderOn = false,
    this.liveRound,
    this.champion,
  });

  int get filled => seats.length;
  int get free => edition.capacity - filled;
  bool get isFull => free <= 0;

  TournamentRegistration copyWith({
    TournamentRegistrationStatus? status,
    List<TournamentSeat>? seats,
    int? mySeat,
    bool clearMySeat = false,
    int? waitingCount,
    bool? onWaitingList,
    bool? reminderOn,
  }) => TournamentRegistration(
    edition: edition,
    status: status ?? this.status,
    seats: seats ?? this.seats,
    mySeat: clearMySeat ? null : (mySeat ?? this.mySeat),
    waitingCount: waitingCount ?? this.waitingCount,
    onWaitingList: onWaitingList ?? this.onWaitingList,
    reminderOn: reminderOn ?? this.reminderOn,
    liveRound: liveRound,
    champion: champion,
  );

  @override
  List<Object?> get props => [
    edition,
    status,
    seats,
    mySeat,
    waitingCount,
    onWaitingList,
    reminderOn,
    liveRound,
    champion,
  ];
}

// ─── The Tournament tab ───────────────────────────────────────────────────

/// One card of the tab: the night as announced and where it stands.
class TournamentSummary extends Equatable {
  final TournamentEdition edition;

  /// `open`, `registered`, `full`, `closed` or `finished`.
  final TournamentRegistrationStatus status;
  final int seated;
  final int? mySeat;
  final bool onWaitingList;
  final int? liveRound;

  /// The bracket exists and can be opened.
  final bool drawn;
  final TournamentPlayer? champion;

  const TournamentSummary({
    required this.edition,
    required this.status,
    this.seated = 0,
    this.mySeat,
    this.onWaitingList = false,
    this.liveRound,
    this.drawn = false,
    this.champion,
  });

  @override
  List<Object?> get props => [
    edition,
    status,
    seated,
    mySeat,
    onWaitingList,
    liveRound,
    drawn,
    champion,
  ];
}

/// What the tab lists: the nights ahead (earliest first) and the finished ones
/// (newest first).
class TournamentOverview extends Equatable {
  final List<TournamentSummary> active;
  final List<TournamentSummary> completed;

  const TournamentOverview({this.active = const [], this.completed = const []});

  bool get isEmpty => active.isEmpty && completed.isEmpty;

  @override
  List<Object?> get props => [active, completed];
}

// ─── Bracket (21g–21k) ────────────────────────────────────────────────────

class TournamentPlayer extends Equatable {
  final String id;

  /// «نوید ا.» — first name and the initial of the family name.
  final String name;
  final String initial;
  final TournamentTint tint;

  const TournamentPlayer({
    required this.id,
    required this.name,
    required this.initial,
    required this.tint,
  });

  @override
  List<Object?> get props => [id, name, initial, tint];
}

/// One duel. Who plays it is positional: match `j` of a round is between
/// slots `2j` and `2j+1` of that round's column (see
/// [TournamentBracket.column]). Scores are `[slot 2j, slot 2j+1]`.
class TournamentMatch extends Equatable {
  final String? winnerId;
  final int? scoreA;
  final int? scoreB;

  const TournamentMatch({this.winnerId, this.scoreA, this.scoreB});

  bool get decided => winnerId != null;

  @override
  List<Object?> get props => [winnerId, scoreA, scoreB];
}

class TournamentRound extends Equatable {
  /// Players still in at this round (16, 8, 4, 2 …).
  final int size;
  final TournamentRoundStatus status;
  final DateTime startsAt;

  /// When the round's window closes (the live round's countdown).
  final DateTime endsAt;
  final List<TournamentMatch> matches;

  const TournamentRound({
    required this.size,
    required this.status,
    required this.startsAt,
    required this.endsAt,
    required this.matches,
  });

  bool get decided => matches.every((m) => m.decided);

  @override
  List<Object?> get props => [size, status, startsAt, endsAt, matches];
}

class TournamentBracket extends Equatable {
  final String editionId;
  final String title;

  /// The draw: every player in bracket order (slot 0 at the top); a power of
  /// two of them.
  final List<TournamentPlayer> players;

  /// log2(players) rounds, halving down to the single final.
  final List<TournamentRound> rounds;
  final String myId;

  /// What the signed-in player wins if they take the cup (shown on the
  /// champion card); null when it is not known.
  final TournamentPrize? championPrize;

  /// True once the champion prize has been claimed.
  final bool prizeClaimed;

  const TournamentBracket({
    required this.editionId,
    this.title = '',
    required this.players,
    required this.rounds,
    required this.myId,
    this.championPrize,
    this.prizeClaimed = false,
  });

  /// Rounds whose duels are all decided: 0 right after the draw … every round
  /// once the cup has an owner.
  int get stage {
    var n = 0;
    while (n < rounds.length && rounds[n].decided) {
      n++;
    }
    return n;
  }

  bool get finished => stage == rounds.length;

  /// A round is being played now.
  bool get live =>
      !finished && rounds[stage].status == TournamentRoundStatus.live;

  /// The round that is next (or being played); null when [finished].
  TournamentRound? get currentRound => finished ? null : rounds[stage];

  /// Column `k` of the tree: the players who play round `k + 1` (column 0 is
  /// the draw, the last column the champion). A slot is null until it is decided.
  List<String?> column(int k) {
    if (k == 0) return [for (final p in players) p.id];
    return [for (final m in rounds[k - 1].matches) m.winnerId];
  }

  TournamentPlayer player(String id) => players.firstWhere((p) => p.id == id);

  /// The slot the signed-in player holds in column [k], or -1.
  int myIndexIn(int k) => column(k).indexOf(myId);

  String? get championId => finished ? column(rounds.length).first : null;

  /// The round the signed-in player lost in, or null while they are alive
  /// (or took the cup).
  int? get myExitRound {
    for (var k = 0; k < rounds.length; k++) {
      final i = myIndexIn(k);
      if (i < 0) continue;
      if (!rounds[k].matches[i >> 1].decided) return null;
      if (rounds[k].matches[i >> 1].winnerId != myId) return k;
    }
    return null;
  }

  TournamentBracket copyWith({bool? prizeClaimed}) => TournamentBracket(
    editionId: editionId,
    title: title,
    players: players,
    rounds: rounds,
    myId: myId,
    championPrize: championPrize,
    prizeClaimed: prizeClaimed ?? this.prizeClaimed,
  );

  @override
  List<Object?> get props => [
    editionId,
    title,
    players,
    rounds,
    myId,
    championPrize,
    prizeClaimed,
  ];
}
