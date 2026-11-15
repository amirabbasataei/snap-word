import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/data/league_repository.dart';

/// Which registration page the mock serves first.
typedef MockRegistrationStart = LeagueRegistrationStatus;

/// Realistic sample data for the league screens until the backend exists. It
/// is a small state machine, not a fixture: `register()` really takes seat 12,
/// `cancelRegistration()` frees it, `claimPrize()` marks the cup claimed — so
/// the screens can be driven end to end.
///
/// Everything time-based is relative to [now], so a golden test passes a fixed
/// clock and gets identical countdowns.
class MockLeagueRepository implements LeagueRepository {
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
  LeagueException? failNext;

  /// Serve "no league scheduled".
  bool noLeague;

  /// Time to the next round in the bracket's waiting phases, per stage.
  static const _waitFor = [
    Duration(minutes: 18, seconds: 40),
    Duration(minutes: 25, seconds: 10),
    Duration(minutes: 24, seconds: 35),
    Duration(minutes: 26, seconds: 5),
  ];
  static const _liveLeft = Duration(minutes: 9, seconds: 20);

  late LeagueRegistration _registration;
  late LeagueBracket _bracket;

  MockLeagueRepository({
    DateTime Function()? now,
    this.latency = const Duration(milliseconds: 350),
    this.untilStart = const Duration(hours: 3, minutes: 24, seconds: 15),
    this.firstRoundStart,
    this.start = LeagueRegistrationStatus.open,
    this.bracketStage = 1,
    this.bracketLive = true,
    this.playerAlive = true,
    this.noLeague = false,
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

  @override
  Future<LeagueRegistration?> fetchRegistration() =>
      _call(() => noLeague ? null : _registration);

  @override
  Future<LeagueRegistration> register() => _call(() {
    final r = _registration;
    switch (r.status) {
      case LeagueRegistrationStatus.registered:
        return r;
      case LeagueRegistrationStatus.needsVerification:
        throw const LeagueException(
          code: 'phone_not_verified',
          message: 'اول شمارهٔ موبایلت رو تأیید کن',
        );
      case LeagueRegistrationStatus.full:
        throw const LeagueException(
          code: 'league_full',
          message: 'ظرفیت لیگ پر شده',
        );
      case LeagueRegistrationStatus.closed:
        throw const LeagueException(
          code: 'league_closed',
          message: 'ثبت‌نام این لیگ بسته شده',
        );
      case LeagueRegistrationStatus.open:
        final number = r.filled + 1;
        final seats = [
          ...r.seats,
          LeagueSeat(number: number, initial: 'آ', tint: LeagueTint.indigo),
        ];
        final filled = seats.length >= r.edition.capacity;
        return _registration = r.copyWith(
          status:
              filled
                  ? LeagueRegistrationStatus.full
                  : LeagueRegistrationStatus.registered,
          seats: seats,
          mySeat: number,
        );
    }
  });

  @override
  Future<LeagueRegistration> cancelRegistration() => _call(() {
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
      status: LeagueRegistrationStatus.open,
      seats: [
        for (final s in r.seats)
          if (s.number != mine) s,
      ],
      clearMySeat: true,
      reminderOn: false,
    );
  });

  @override
  Future<LeagueRegistration> joinWaitingList() => _call(() {
    final r = _registration;
    if (r.status != LeagueRegistrationStatus.full || r.onWaitingList) return r;
    return _registration = r.copyWith(
      waitingCount: r.waitingCount + 1,
      onWaitingList: true,
    );
  });

  @override
  Future<LeagueRegistration> setReminder(bool on) => _call(() {
    final r = _registration;
    if (r.status != LeagueRegistrationStatus.registered) {
      throw const LeagueException(
        code: 'league_not_registered',
        message: 'اول باید توی لیگ ثبت‌نام کنی',
      );
    }
    return _registration = r.copyWith(reminderOn: on);
  });

  // ─── bracket ────────────────────────────────────────────────────────────

  @override
  Future<LeagueBracket?> fetchBracket() =>
      _call(() => noLeague ? null : _bracket);

  @override
  Future<String> joinMyMatch() => _call(() {
    throw const LeagueException(
      code: 'league_unavailable',
      message: 'بازی لیگ هنوز راه نیفتاده',
    );
  });

  @override
  Future<LeagueBracket> claimPrize() => _call(() {
    if (_bracket.championId != _bracket.myId) {
      throw const LeagueException(
        code: 'league_no_prize',
        message: 'جایزه‌ای برای دریافت نداری',
      );
    }
    return _bracket = _bracket.copyWith(prizeClaimed: true);
  });

  // ─── sample data ────────────────────────────────────────────────────────

  static const _prizes = [
    LeaguePrize(
      tier: LeaguePrizeTier.champion,
      coins: 1000,
      chargeToman: 100000,
    ),
    LeaguePrize(tier: LeaguePrizeTier.finalist, coins: 500),
    LeaguePrize(tier: LeaguePrizeTier.semiFinalist, coins: 200, badge: true),
  ];

  static const _kinds = [
    LeagueRoundKind.roundOf16,
    LeagueRoundKind.quarterFinal,
    LeagueRoundKind.semiFinal,
    LeagueRoundKind.final_,
  ];

  LeagueEdition _edition(DateTime startsAt) => LeagueEdition(
    id: 'league-friday-night',
    title: 'لیگ حذفی جمعه‌شب',
    startsAt: startsAt,
    capacity: 16,
    roundMinutes: 30,
    noShowMinutes: 5,
    reminderMinutesBefore: 10,
    drawMinutesBefore: 5,
    freeEntry: true,
    rounds: [
      for (var k = 0; k < 4; k++)
        LeagueRoundInfo(
          kind: _kinds[k],
          startsAt: startsAt.add(Duration(minutes: 30 * k)),
          matchCount: 8 >> k,
        ),
    ],
    prizes: _prizes,
  );

  /// Letter and accent of the 16 registered players, in seat order.
  static const _seatPeople = [
    ('ن', LeagueTint.indigo),
    ('پ', LeagueTint.coral),
    ('ح', LeagueTint.teal),
    ('م', LeagueTint.amber),
    ('س', LeagueTint.indigo),
    ('ز', LeagueTint.coral),
    ('ک', LeagueTint.amber),
    ('ا', LeagueTint.teal),
    ('ب', LeagueTint.coral),
    ('ر', LeagueTint.indigo),
    ('ل', LeagueTint.amber),
    ('ف', LeagueTint.teal),
    ('ش', LeagueTint.coral),
    ('ت', LeagueTint.indigo),
    ('ی', LeagueTint.teal),
    ('ق', LeagueTint.amber),
  ];

  LeagueRegistration _buildRegistration(LeagueRegistrationStatus status) {
    final filled = switch (status) {
      LeagueRegistrationStatus.open ||
      LeagueRegistrationStatus.needsVerification => 11,
      LeagueRegistrationStatus.registered => 12,
      LeagueRegistrationStatus.full || LeagueRegistrationStatus.closed => 16,
    };
    final mine = status == LeagueRegistrationStatus.registered ? 12 : null;
    final startsAt =
        firstRoundStart ??
        (status == LeagueRegistrationStatus.closed
            ? now().subtract(const Duration(minutes: 5))
            : now().add(untilStart));
    return LeagueRegistration(
      edition: _edition(startsAt),
      status: status,
      seats: [
        for (var i = 0; i < filled; i++)
          i + 1 == mine
              ? const LeagueSeat(
                number: 12,
                initial: 'آ',
                tint: LeagueTint.indigo,
              )
              : LeagueSeat(
                number: i + 1,
                initial: _seatPeople[i].$1,
                tint: _seatPeople[i].$2,
              ),
      ],
      mySeat: mine,
      waitingCount: status == LeagueRegistrationStatus.full ? 7 : 0,
      reminderOn: status == LeagueRegistrationStatus.registered,
      liveRound:
          status == LeagueRegistrationStatus.closed
              ? LeagueRoundKind.roundOf16
              : null,
    );
  }

  static const _people = [
    ('نوید ا.', 'ن', LeagueTint.indigo),
    ('پریسا ب.', 'پ', LeagueTint.coral),
    ('حسین ط.', 'ح', LeagueTint.teal),
    ('مریم ک.', 'م', LeagueTint.amber),
    ('سینا ر.', 'س', LeagueTint.indigo),
    ('زهرا ب.', 'ز', LeagueTint.coral),
    ('آرش ر.', 'آ', LeagueTint.indigo),
    ('کامران د.', 'ک', LeagueTint.amber),
    ('الهام ف.', 'ا', LeagueTint.coral),
    ('بهنام ج.', 'ب', LeagueTint.teal),
    ('ساره ن.', 'س', LeagueTint.indigo),
    ('امیر ش.', 'ا', LeagueTint.amber),
    ('ندا ق.', 'ن', LeagueTint.coral),
    ('رضا ل.', 'ر', LeagueTint.teal),
    ('ملیکا ت.', 'م', LeagueTint.indigo),
    ('پارسا ی.', 'پ', LeagueTint.amber),
  ];

  /// The player (slot 6) is «آرش ر.».
  static const _me = 6;

  /// Winner of each round-`k` match `j`, by player index, for a night in
  /// which the player either goes all the way or loses in the quarter-final.
  List<List<int>> _winners() {
    final w1 = [0, 3, 4, _me, 9, 10, 12, 15];
    final w2 = [0, playerAlive ? _me : 4, 10, 15];
    final w3 = [playerAlive ? _me : 0, 15];
    final w4 = [playerAlive ? _me : 0];
    return [w1, w2, w3, w4];
  }

  LeagueBracket _buildBracket() {
    final stage = bracketStage.clamp(0, 4);
    final live = bracketLive && stage < 4;
    final winners = _winners();
    final cols = <List<int>>[List.generate(16, (i) => i), ...winners];
    final t = now();

    // The round that is next (or on) anchors every other round's time.
    final DateTime anchor;
    if (firstRoundStart != null) {
      anchor = firstRoundStart!.add(Duration(minutes: 30 * stage.clamp(0, 3)));
    } else if (stage == 4) {
      anchor = t.subtract(const Duration(minutes: 100));
    } else if (live) {
      anchor = t.add(_liveLeft - const Duration(minutes: 30));
    } else {
      anchor = t.add(_waitFor[stage]);
    }
    final ref = stage == 4 ? 0 : stage;

    final rounds = <LeagueRound>[];
    for (var k = 0; k < 4; k++) {
      final startsAt = anchor.add(Duration(minutes: 30 * (k - ref)));
      final status =
          k < stage
              ? LeagueRoundStatus.done
              : (k == stage && live
                  ? LeagueRoundStatus.live
                  : LeagueRoundStatus.upcoming);
      rounds.add(
        LeagueRound(
          kind: _kinds[k],
          status: status,
          startsAt: startsAt,
          endsAt: startsAt.add(const Duration(minutes: 30)),
          matches: [
            for (var j = 0; j < winners[k].length; j++)
              if (k < stage)
                _decided(k, j, cols[k][2 * j], winners[k][j])
              else
                const LeagueMatch(),
          ],
        ),
      );
    }

    return LeagueBracket(
      editionId: 'league-friday-night',
      players: [
        for (var i = 0; i < 16; i++)
          LeaguePlayer(
            id: _id(i),
            name: _people[i].$1,
            initial: _people[i].$2,
            tint: _people[i].$3,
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
  static LeagueMatch _decided(int k, int j, int slotA, int winner) {
    final win = 110 + 8 * k + 5 * (j % 3);
    final lose = win - 20 - 3 * (j % 2);
    final aWon = winner == slotA;
    return LeagueMatch(
      winnerId: _id(winner),
      scoreA: aWon ? win : lose,
      scoreB: aWon ? lose : win,
    );
  }
}
