import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';

/// Which registration page the mock serves first.
typedef MockRegistrationStart = TournamentRegistrationStatus;

/// Realistic sample data for the tournament screens until the backend exists. It
/// is a small state machine, not a fixture: `register()` really takes seat 12,
/// `cancelRegistration()` frees it, `claimPrize()` marks the cup claimed — so
/// the screens can be driven end to end.
///
/// Everything time-based is relative to [now], so a golden test passes a fixed
/// clock and gets identical countdowns.
class MockTournamentRepository implements TournamentRepository {
  /// Clock the schedule is built on.
  final DateTime Function() now;

  /// Simulated network delay of every call.
  final Duration latency;

  /// Time from [now] to the first round when the repository is created.
  final Duration untilStart;

  /// A fixed schedule: the first round's start, the others follow every 30
  /// minutes. When null the schedule is anchored on [now] (so a running app
  /// always shows sensible countdowns).
  final DateTime? firstRoundStart;

  /// What the player is, in the registration, at the start.
  MockRegistrationStart start;

  /// Bracket stage served (0 = right after the draw … 4 = cup decided).
  int bracketStage;

  /// With [bracketStage] < 4: the next round is being played right now.
  bool bracketLive;

  /// False: the player lost in the quarter-finals (round 2).
  bool playerAlive;

  /// When set, the next call fails with it (then clears itself).
  TournamentException? failNext;

  /// Serve "no tournament scheduled".
  bool noTournament;

  /// The draw size served (a power of two, 4 … 256).
  final int capacity;

  /// Time to the next round in the bracket's waiting phases, per stage.
  static const _waitFor = [
    Duration(minutes: 18, seconds: 40),
    Duration(minutes: 25, seconds: 10),
    Duration(minutes: 24, seconds: 35),
    Duration(minutes: 26, seconds: 5),
  ];
  static const _liveLeft = Duration(minutes: 9, seconds: 20);

  late TournamentRegistration _registration;
  late TournamentBracket _bracket;

  MockTournamentRepository({
    DateTime Function()? now,
    this.latency = const Duration(milliseconds: 350),
    this.untilStart = const Duration(hours: 3, minutes: 24, seconds: 15),
    this.firstRoundStart,
    this.start = TournamentRegistrationStatus.open,
    this.bracketStage = 1,
    this.bracketLive = true,
    this.playerAlive = true,
    this.noTournament = false,
    this.capacity = 16,
  }) : now = now ?? DateTime.now {
    _registration = _buildRegistration(start);
    _bracket = _buildBracket();
  }

  /// Rebuilds the served data from the current scenario fields.
  void reset() {
    _registration = _buildRegistration(start);
    _bracket = _buildBracket();
  }

  Future<T> _call<T>(T Function() body) async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    final error = failNext;
    if (error != null) {
      failNext = null;
      throw error;
    }
    return body();
  }

  // ─── registration ───────────────────────────────────────────────────────

  /// The finished nights the overview lists.
  List<TournamentSummary> completed = const [];

  @override
  Future<TournamentOverview> fetchOverview() => _call(() {
    final r = _registration;
    return TournamentOverview(
      active: [
        if (!noTournament)
          TournamentSummary(
            edition: r.edition,
            status:
                r.status == TournamentRegistrationStatus.needsVerification
                    ? TournamentRegistrationStatus.open
                    : r.status,
            seated: r.filled,
            mySeat: r.mySeat,
            onWaitingList: r.onWaitingList,
            liveRound: r.liveRound,
            drawn: r.status == TournamentRegistrationStatus.closed,
          ),
      ],
      completed: completed,
    );
  });

  @override
  Future<TournamentRegistration?> fetchRegistration(String id) =>
      _call(() => noTournament ? null : _registration);

  @override
  Future<TournamentRegistration> register(String id) => _call(() {
    final r = _registration;
    switch (r.status) {
      case TournamentRegistrationStatus.registered:
        return r;
      case TournamentRegistrationStatus.needsVerification:
        throw const TournamentException(
          code: 'phone_not_verified',
          message: 'اول شمارهٔ موبایلت رو تأیید کن',
        );
      case TournamentRegistrationStatus.full:
        throw const TournamentException(
          code: 'tournament_full',
          message: 'ظرفیت تورنمنت پر شده',
        );
      case TournamentRegistrationStatus.closed:
      case TournamentRegistrationStatus.finished:
        throw const TournamentException(
          code: 'tournament_closed',
          message: 'ثبت‌نام این تورنمنت بسته شده',
        );
      case TournamentRegistrationStatus.open:
        final number = r.filled + 1;
        final seats = [
          ...r.seats,
          TournamentSeat(
            number: number,
            initial: 'آ',
            tint: TournamentTint.indigo,
          ),
        ];
        final filled = seats.length >= r.edition.capacity;
        return _registration = r.copyWith(
          status:
              filled
                  ? TournamentRegistrationStatus.full
                  : TournamentRegistrationStatus.registered,
          seats: seats,
          mySeat: number,
        );
    }
  });

  @override
  Future<TournamentRegistration> cancelRegistration(String id) => _call(() {
    final r = _registration;
    if (r.onWaitingList) {
      return _registration = r.copyWith(
        waitingCount: r.waitingCount - 1,
        onWaitingList: false,
      );
    }
    final mine = r.mySeat;
    if (mine == null) return r;
    return _registration = r.copyWith(
      status: TournamentRegistrationStatus.open,
      seats: [
        for (final s in r.seats)
          if (s.number != mine) s,
      ],
      clearMySeat: true,
      reminderOn: false,
    );
  });

  @override
  Future<TournamentRegistration> joinWaitingList(String id) => _call(() {
    final r = _registration;
    if (r.status != TournamentRegistrationStatus.full || r.onWaitingList)
      return r;
    return _registration = r.copyWith(
      waitingCount: r.waitingCount + 1,
      onWaitingList: true,
    );
  });

  @override
  Future<TournamentRegistration> setReminder(String id, bool on) => _call(() {
    final r = _registration;
    if (r.status != TournamentRegistrationStatus.registered) {
      throw const TournamentException(
        code: 'tournament_not_registered',
        message: 'اول باید توی تورنمنت ثبت‌نام کنی',
      );
    }
    return _registration = r.copyWith(reminderOn: on);
  });

  // ─── bracket ────────────────────────────────────────────────────────────

  @override
  Future<TournamentBracket?> fetchBracket(String id) =>
      _call(() => noTournament ? null : _bracket);

  @override
  Future<String> joinMyMatch(String id) => _call(() {
    throw const TournamentException(
      code: 'tournament_unavailable',
      message: 'بازی تورنمنت هنوز راه نیفتاده',
    );
  });

  @override
  Future<TournamentBracket> claimPrize(String id) => _call(() {
    if (_bracket.championId != _bracket.myId) {
      throw const TournamentException(
        code: 'tournament_no_prize',
        message: 'جایزه‌ای برای دریافت نداری',
      );
    }
    return _bracket = _bracket.copyWith(prizeClaimed: true);
  });

  // ─── sample data ────────────────────────────────────────────────────────

  static const _prizes = [
    TournamentPrize(
      tier: TournamentPrizeTier.champion,
      coins: 1000,
      dataGb: 30,
    ),
    TournamentPrize(tier: TournamentPrizeTier.finalist, coins: 500),
    TournamentPrize(
      tier: TournamentPrizeTier.semiFinalist,
      coins: 200,
      badge: true,
    ),
  ];

  int get _roundCount => capacity.bitLength - 1;

  TournamentEdition _edition(DateTime startsAt) => TournamentEdition(
    id: 'tournament-friday-night',
    title: 'تورنمنت جمعه‌شب',
    startsAt: startsAt,
    capacity: capacity,
    roundMinutes: 30,
    noShowMinutes: 5,
    reminderMinutesBefore: 10,
    drawMinutesBefore: 5,
    freeEntry: true,
    rounds: [
      for (var k = 0; k < _roundCount; k++)
        TournamentRoundInfo(
          size: capacity >> k,
          startsAt: startsAt.add(Duration(minutes: 30 * k)),
          matchCount: capacity >> (k + 1),
        ),
    ],
    prizes: _prizes,
  );

  /// Letter and accent of the 16 registered players, in seat order.
  static const _seatPeople = [
    ('ن', TournamentTint.indigo),
    ('پ', TournamentTint.coral),
    ('ح', TournamentTint.teal),
    ('م', TournamentTint.amber),
    ('س', TournamentTint.indigo),
    ('ز', TournamentTint.coral),
    ('ک', TournamentTint.amber),
    ('ا', TournamentTint.teal),
    ('ب', TournamentTint.coral),
    ('ر', TournamentTint.indigo),
    ('ل', TournamentTint.amber),
    ('ف', TournamentTint.teal),
    ('ش', TournamentTint.coral),
    ('ت', TournamentTint.indigo),
    ('ی', TournamentTint.teal),
    ('ق', TournamentTint.amber),
  ];

  TournamentRegistration _buildRegistration(
    TournamentRegistrationStatus status,
  ) {
    final most = capacity * 11 ~/ 16;
    final filled = switch (status) {
      TournamentRegistrationStatus.open ||
      TournamentRegistrationStatus.needsVerification => most,
      TournamentRegistrationStatus.registered => most + 1,
      TournamentRegistrationStatus.full ||
      TournamentRegistrationStatus.closed ||
      TournamentRegistrationStatus.finished => capacity,
    };
    final mine =
        status == TournamentRegistrationStatus.registered ? filled : null;
    final startsAt =
        firstRoundStart ??
        (status == TournamentRegistrationStatus.closed
            ? now().subtract(const Duration(minutes: 5))
            : now().add(untilStart));
    return TournamentRegistration(
      edition: _edition(startsAt),
      status: status,
      seats: [
        for (var i = 0; i < filled; i++)
          i + 1 == mine
              ? TournamentSeat(
                number: i + 1,
                initial: 'آ',
                tint: TournamentTint.indigo,
              )
              : TournamentSeat(
                number: i + 1,
                initial: _seatPeople[i % _seatPeople.length].$1,
                tint: _seatPeople[i % _seatPeople.length].$2,
              ),
      ],
      mySeat: mine,
      waitingCount: status == TournamentRegistrationStatus.full ? 7 : 0,
      reminderOn: status == TournamentRegistrationStatus.registered,
      liveRound:
          status == TournamentRegistrationStatus.closed ? capacity : null,
      champion:
          status == TournamentRegistrationStatus.finished
              ? const TournamentPlayer(
                id: 'player-1',
                name: 'نوید ا.',
                initial: 'ن',
                tint: TournamentTint.indigo,
              )
              : null,
    );
  }

  static const _people = [
    ('نوید ا.', 'ن', TournamentTint.indigo),
    ('پریسا ب.', 'پ', TournamentTint.coral),
    ('حسین ط.', 'ح', TournamentTint.teal),
    ('مریم ک.', 'م', TournamentTint.amber),
    ('سینا ر.', 'س', TournamentTint.indigo),
    ('زهرا ب.', 'ز', TournamentTint.coral),
    ('آرش ر.', 'آ', TournamentTint.indigo),
    ('کامران د.', 'ک', TournamentTint.amber),
    ('الهام ف.', 'ا', TournamentTint.coral),
    ('بهنام ج.', 'ب', TournamentTint.teal),
    ('ساره ن.', 'س', TournamentTint.indigo),
    ('امیر ش.', 'ا', TournamentTint.amber),
    ('ندا ق.', 'ن', TournamentTint.coral),
    ('رضا ل.', 'ر', TournamentTint.teal),
    ('ملیکا ت.', 'م', TournamentTint.indigo),
    ('پارسا ی.', 'پ', TournamentTint.amber),
  ];

  /// The player: slot 6 («آرش ر.» in the 16-player night).
  int get _me => capacity > 6 ? 6 : 2;

  /// Winner of each round-`k` match `j`, by player index, for a night in
  /// which the player either goes all the way or loses in the second round.
  List<List<int>> _winners() {
    if (capacity == 16) {
      final w1 = [0, 3, 4, _me, 9, 10, 12, 15];
      final w2 = [0, playerAlive ? _me : 4, 10, 15];
      final w3 = [playerAlive ? _me : 0, 15];
      final w4 = [playerAlive ? _me : 0];
      return [w1, w2, w3, w4];
    }
    var column = List.generate(capacity, (i) => i);
    final out = <List<int>>[];
    for (var k = 0; k < _roundCount; k++) {
      column = [
        for (var j = 0; j < column.length ~/ 2; j++)
          (column[2 * j] == _me || column[2 * j + 1] == _me) &&
                  (playerAlive || k == 0)
              ? _me
              : column[2 * j],
      ];
      out.add(column);
    }
    return out;
  }

  TournamentBracket _buildBracket() {
    final rounds_ = _roundCount;
    final stage = bracketStage.clamp(0, rounds_);
    final live = bracketLive && stage < rounds_;
    final winners = _winners();
    final cols = <List<int>>[List.generate(capacity, (i) => i), ...winners];
    final t = now();

    // The round that is next (or on) anchors every other round's time.
    final DateTime anchor;
    if (firstRoundStart != null) {
      anchor = firstRoundStart!.add(
        Duration(minutes: 30 * stage.clamp(0, rounds_ - 1)),
      );
    } else if (stage == rounds_) {
      anchor = t.subtract(const Duration(minutes: 100));
    } else if (live) {
      anchor = t.add(_liveLeft - const Duration(minutes: 30));
    } else {
      anchor = t.add(_waitFor[stage % _waitFor.length]);
    }
    final ref = stage == rounds_ ? 0 : stage;

    final rounds = <TournamentRound>[];
    for (var k = 0; k < rounds_; k++) {
      final startsAt = anchor.add(Duration(minutes: 30 * (k - ref)));
      final status =
          k < stage
              ? TournamentRoundStatus.done
              : (k == stage && live
                  ? TournamentRoundStatus.live
                  : TournamentRoundStatus.upcoming);
      rounds.add(
        TournamentRound(
          size: capacity >> k,
          status: status,
          startsAt: startsAt,
          endsAt: startsAt.add(const Duration(minutes: 30)),
          matches: [
            for (var j = 0; j < winners[k].length; j++)
              if (k < stage)
                _decided(k, j, cols[k][2 * j], winners[k][j])
              else
                const TournamentMatch(),
          ],
        ),
      );
    }

    return TournamentBracket(
      editionId: 'tournament-friday-night',
      players: [
        for (var i = 0; i < capacity; i++)
          TournamentPlayer(
            id: _id(i),
            name: _people[i % _people.length].$1,
            initial: _people[i % _people.length].$2,
            tint: _people[i % _people.length].$3,
          ),
      ],
      rounds: rounds,
      myId: _id(_me),
      championPrize: _prizes.first,
    );
  }

  static String _id(int i) => 'player-${i + 1}';

  /// A finished duel with plausible scores; the winner always scores more.
  /// [slotA] is the player in the upper slot.
  static TournamentMatch _decided(int k, int j, int slotA, int winner) {
    final win = 110 + 8 * k + 5 * (j % 3);
    final lose = win - 20 - 3 * (j % 2);
    final aWon = winner == slotA;
    return TournamentMatch(
      winnerId: _id(winner),
      scoreA: aWon ? win : lose,
      scoreB: aWon ? lose : win,
    );
  }
}
