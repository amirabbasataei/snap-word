import 'package:equatable/equatable.dart';

/// Domain models of «لیگ حذفی» (the Friday-night 16-player knockout league;
/// canvas pages 21a–21k). Pure data: no colours, no Persian copy, no widgets.
/// The mock repository and the real backend both produce exactly these, and
/// the Home league module (canvas 21p–21s) reads the same `LeagueEdition`.

/// Avatar colour. Assigned by the server so every client draws a player the
/// same way (the canvas gives each of the 16 players one of the four accents).
enum LeagueTint { indigo, coral, teal, amber }

/// The four knockout rounds of a 16-player draw, in play order.
enum LeagueRoundKind { roundOf16, quarterFinal, semiFinal, final_ }

enum LeagueRoundStatus { upcoming, live, done }

enum LeaguePrizeTier { champion, finalist, semiFinalist }

/// One round of the night: when it opens, when its window closes, how many
/// duels it holds (8 · 4 · 2 · 1).
class LeagueRoundInfo extends Equatable {
  final LeagueRoundKind kind;
  final DateTime startsAt;
  final int matchCount;

  const LeagueRoundInfo({
    required this.kind,
    required this.startsAt,
    required this.matchCount,
  });

  @override
  List<Object?> get props => [kind, startsAt, matchCount];
}

/// What a tier wins. Every part is optional except the coins.
class LeaguePrize extends Equatable {
  final LeaguePrizeTier tier;
  final int coins;

  /// Phone top-up in Toman (champion only today), e.g. 100000.
  final int? chargeToman;

  /// Whether the tier also earns the «لیگ حذفی» badge.
  final bool badge;

  const LeaguePrize({
    required this.tier,
    required this.coins,
    this.chargeToman,
    this.badge = false,
  });

  @override
  List<Object?> get props => [tier, coins, chargeToman, badge];
}

/// A league night as announced: shared by the registration page, the bracket
/// and (later) the Home module.
class LeagueEdition extends Equatable {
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
  final List<LeagueRoundInfo> rounds;
  final List<LeaguePrize> prizes;

  const LeagueEdition({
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

enum LeagueRegistrationStatus {
  /// Seats left, the player is not in.
  open,

  /// The player holds a seat.
  registered,

  /// All seats taken; a waiting list is open.
  full,

  /// The league already started: watch only.
  closed,

  /// Seats left, but the player's phone number is not verified (prizes are
  /// paid per verified number).
  needsVerification,
}

/// A taken seat: its 1-based number and who sits there.
class LeagueSeat extends Equatable {
  final int number;
  final String initial;
  final LeagueTint tint;

  const LeagueSeat({
    required this.number,
    required this.initial,
    required this.tint,
  });

  @override
  List<Object?> get props => [number, initial, tint];
}

class LeagueRegistration extends Equatable {
  final LeagueEdition edition;
  final LeagueRegistrationStatus status;

  /// Taken seats only, in seat order.
  final List<LeagueSeat> seats;

  /// The player's own seat number (1-based) while [status] is `registered`.
  final int? mySeat;
  final int waitingCount;

  /// The player is on the waiting list of a full league (the canvas draws no
  /// state for this: the bar shows a note and a way out, see
  /// `LeagueRegistrationBar`).
  final bool onWaitingList;
  final bool reminderOn;

  /// While `closed`: the round that is being played right now.
  final LeagueRoundKind? liveRound;

  const LeagueRegistration({
    required this.edition,
    required this.status,
    required this.seats,
    this.mySeat,
    this.waitingCount = 0,
    this.onWaitingList = false,
    this.reminderOn = false,
    this.liveRound,
  });

  int get filled => seats.length;
  int get free => edition.capacity - filled;
  bool get isFull => free <= 0;

  LeagueRegistration copyWith({
    LeagueRegistrationStatus? status,
    List<LeagueSeat>? seats,
    int? mySeat,
    bool clearMySeat = false,
    int? waitingCount,
    bool? onWaitingList,
    bool? reminderOn,
  }) => LeagueRegistration(
    edition: edition,
    status: status ?? this.status,
    seats: seats ?? this.seats,
    mySeat: clearMySeat ? null : (mySeat ?? this.mySeat),
    waitingCount: waitingCount ?? this.waitingCount,
    onWaitingList: onWaitingList ?? this.onWaitingList,
    reminderOn: reminderOn ?? this.reminderOn,
    liveRound: liveRound,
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
  ];
}

// ─── Bracket (21g–21k) ────────────────────────────────────────────────────

class LeaguePlayer extends Equatable {
  final String id;

  /// «نوید ا.» — first name and the initial of the family name.
  final String name;
  final String initial;
  final LeagueTint tint;

  const LeaguePlayer({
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
/// [LeagueBracket.column]). Scores are `[slot 2j, slot 2j+1]`.
class LeagueMatch extends Equatable {
  final String? winnerId;
  final int? scoreA;
  final int? scoreB;

  const LeagueMatch({this.winnerId, this.scoreA, this.scoreB});

  bool get decided => winnerId != null;

  @override
  List<Object?> get props => [winnerId, scoreA, scoreB];
}

class LeagueRound extends Equatable {
  final LeagueRoundKind kind;
  final LeagueRoundStatus status;
  final DateTime startsAt;

  /// When the round's window closes (the live round's countdown).
  final DateTime endsAt;
  final List<LeagueMatch> matches;

  const LeagueRound({
    required this.kind,
    required this.status,
    required this.startsAt,
    required this.endsAt,
    required this.matches,
  });

  bool get decided => matches.every((m) => m.decided);

  @override
  List<Object?> get props => [kind, status, startsAt, endsAt, matches];
}

class LeagueBracket extends Equatable {
  final String editionId;

  /// The draw: 16 players in bracket order (slot 0 at the top).
  final List<LeaguePlayer> players;

  /// Four rounds holding 8 · 4 · 2 · 1 matches.
  final List<LeagueRound> rounds;
  final String myId;

  /// What the signed-in player wins if they take the cup (shown on the
  /// champion card); null when it is not known.
  final LeaguePrize? championPrize;

  /// True once the champion prize has been claimed.
  final bool prizeClaimed;

  const LeagueBracket({
    required this.editionId,
    required this.players,
    required this.rounds,
    required this.myId,
    this.championPrize,
    this.prizeClaimed = false,
  });

  /// Rounds whose duels are all decided: 0 right after the draw … 4 when the
  /// cup has an owner.
  int get stage {
    var n = 0;
    while (n < rounds.length && rounds[n].decided) {
      n++;
    }
    return n;
  }

  bool get finished => stage == rounds.length;

  /// A round is being played now.
  bool get live => !finished && rounds[stage].status == LeagueRoundStatus.live;

  /// The round that is next (or being played); null when [finished].
  LeagueRound? get currentRound => finished ? null : rounds[stage];

  /// Column `k` of the tree: the players who play round `k + 1` (column 0 is
  /// the draw, column 4 the champion). A slot is null until it is decided.
  List<String?> column(int k) {
    if (k == 0) return [for (final p in players) p.id];
    return [for (final m in rounds[k - 1].matches) m.winnerId];
  }

  LeaguePlayer player(String id) => players.firstWhere((p) => p.id == id);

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

  LeagueBracket copyWith({bool? prizeClaimed}) => LeagueBracket(
    editionId: editionId,
    players: players,
    rounds: rounds,
    myId: myId,
    championPrize: championPrize,
    prizeClaimed: prizeClaimed ?? this.prizeClaimed,
  );

  @override
  List<Object?> get props => [
    editionId,
    players,
    rounds,
    myId,
    championPrize,
    prizeClaimed,
  ];
}
