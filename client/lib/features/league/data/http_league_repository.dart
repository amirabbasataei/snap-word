import 'package:dio/dio.dart';
import 'package:wordchain/core/network/api_endpoints.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/data/league_repository.dart';

/// The real [LeagueRepository]: REST calls to `/api/v1/league/*`. The server's
/// JSON is exactly the shape of the models, so this only parses it.
class HttpLeagueRepository implements LeagueRepository {
  final Dio _dio;

  HttpLeagueRepository({required Dio dio}) : _dio = dio;

  /// Runs [call]; a failed request becomes a [LeagueException] whose message
  /// is the Persian text of the server's error code, never the server's text.
  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      final code = apiErrorCode(e);
      throw LeagueException(code: code, message: errorMessageFor(code));
    } on LeagueException {
      rethrow;
    } catch (_) {
      throw const LeagueException(
        code: unknownErrorCode,
        message: genericErrorMessage,
      );
    }
  }

  Future<Object?> _data(Future<Response<Map<String, dynamic>>> req) async {
    final res = await req;
    return res.data?['data'];
  }

  LeagueRegistration _registration(Object? data) {
    if (data is! Map<String, dynamic>) {
      throw const LeagueException(
        code: unknownErrorCode,
        message: genericErrorMessage,
      );
    }
    return parseLeagueRegistration(data);
  }

  @override
  Future<LeagueRegistration?> fetchRegistration() => _guard(() async {
    final data = await _data(
      _dio.get<Map<String, dynamic>>(ApiEndpoints.league),
    );
    return data == null ? null : _registration(data);
  });

  @override
  Future<LeagueRegistration> register() => _guard(
    () async => _registration(
      await _data(_dio.post<Map<String, dynamic>>(ApiEndpoints.leagueRegister)),
    ),
  );

  @override
  Future<LeagueRegistration> cancelRegistration() => _guard(
    () async => _registration(
      await _data(
        _dio.delete<Map<String, dynamic>>(ApiEndpoints.leagueRegister),
      ),
    ),
  );

  @override
  Future<LeagueRegistration> joinWaitingList() => _guard(
    () async => _registration(
      await _data(_dio.post<Map<String, dynamic>>(ApiEndpoints.leagueWaiting)),
    ),
  );

  @override
  Future<LeagueRegistration> setReminder(bool on) => _guard(
    () async => _registration(
      await _data(
        _dio.put<Map<String, dynamic>>(
          ApiEndpoints.leagueReminder,
          data: {'on': on},
        ),
      ),
    ),
  );

  @override
  Future<LeagueBracket?> fetchBracket() => _guard(() async {
    final data = await _data(
      _dio.get<Map<String, dynamic>>(ApiEndpoints.leagueBracket),
    );
    return data is Map<String, dynamic> ? parseLeagueBracket(data) : null;
  });

  @override
  Future<String> joinMyMatch() => _guard(() async {
    final data = await _data(
      _dio.post<Map<String, dynamic>>(ApiEndpoints.leagueMatchJoin),
    );
    final room = data is Map<String, dynamic> ? data['room_id'] : null;
    if (room is! String || room.isEmpty) {
      throw const LeagueException(
        code: unknownErrorCode,
        message: genericErrorMessage,
      );
    }
    return room;
  });

  @override
  Future<LeagueBracket> claimPrize() => _guard(() async {
    final data = await _data(
      _dio.post<Map<String, dynamic>>(ApiEndpoints.leaguePrizeClaim),
    );
    if (data is! Map<String, dynamic>) {
      throw const LeagueException(
        code: unknownErrorCode,
        message: genericErrorMessage,
      );
    }
    return parseLeagueBracket(data);
  });
}

// ─── JSON → models (pure, tested without a network) ─────────────────────────

LeagueTint _tint(Object? v) => switch (v) {
  'coral' => LeagueTint.coral,
  'teal' => LeagueTint.teal,
  'amber' => LeagueTint.amber,
  _ => LeagueTint.indigo,
};

LeagueRoundKind _kind(Object? v) => switch (v) {
  'quarter_final' => LeagueRoundKind.quarterFinal,
  'semi_final' => LeagueRoundKind.semiFinal,
  'final' => LeagueRoundKind.final_,
  _ => LeagueRoundKind.roundOf16,
};

LeaguePrizeTier _tier(Object? v) => switch (v) {
  'finalist' => LeaguePrizeTier.finalist,
  'semi_finalist' => LeaguePrizeTier.semiFinalist,
  _ => LeaguePrizeTier.champion,
};

LeagueRegistrationStatus _status(Object? v) => switch (v) {
  'registered' => LeagueRegistrationStatus.registered,
  'full' => LeagueRegistrationStatus.full,
  'closed' => LeagueRegistrationStatus.closed,
  'needs_verification' => LeagueRegistrationStatus.needsVerification,
  _ => LeagueRegistrationStatus.open,
};

LeagueRoundStatus _roundStatus(Object? v) => switch (v) {
  'live' => LeagueRoundStatus.live,
  'done' => LeagueRoundStatus.done,
  _ => LeagueRoundStatus.upcoming,
};

DateTime _time(Object? v) => DateTime.parse(v as String).toLocal();

LeaguePrize parseLeaguePrize(Map<String, dynamic> j) => LeaguePrize(
  tier: _tier(j['tier']),
  coins: (j['coins'] as num?)?.toInt() ?? 0,
  chargeToman: (j['charge_toman'] as num?)?.toInt(),
  badge: j['badge'] == true,
);

LeagueEdition parseLeagueEdition(Map<String, dynamic> j) => LeagueEdition(
  id: j['id'] as String,
  title: j['title'] as String,
  startsAt: _time(j['starts_at']),
  capacity: (j['capacity'] as num).toInt(),
  roundMinutes: (j['round_minutes'] as num).toInt(),
  noShowMinutes: (j['no_show_minutes'] as num).toInt(),
  reminderMinutesBefore: (j['reminder_minutes_before'] as num).toInt(),
  drawMinutesBefore: (j['draw_minutes_before'] as num).toInt(),
  freeEntry: j['free_entry'] != false,
  rounds: [
    for (final r in (j['rounds'] as List).cast<Map<String, dynamic>>())
      LeagueRoundInfo(
        kind: _kind(r['kind']),
        startsAt: _time(r['starts_at']),
        matchCount: (r['match_count'] as num).toInt(),
      ),
  ],
  prizes: [
    for (final p in (j['prizes'] as List).cast<Map<String, dynamic>>())
      parseLeaguePrize(p),
  ],
);

LeagueRegistration parseLeagueRegistration(Map<String, dynamic> j) =>
    LeagueRegistration(
      edition: parseLeagueEdition(j['edition'] as Map<String, dynamic>),
      status: _status(j['status']),
      seats: [
        for (final s in (j['seats'] as List).cast<Map<String, dynamic>>())
          LeagueSeat(
            number: (s['number'] as num).toInt(),
            initial: s['initial'] as String,
            tint: _tint(s['tint']),
          ),
      ],
      mySeat: (j['my_seat'] as num?)?.toInt(),
      waitingCount: (j['waiting_count'] as num?)?.toInt() ?? 0,
      onWaitingList: j['on_waiting_list'] == true,
      reminderOn: j['reminder_on'] == true,
      liveRound: j['live_round'] == null ? null : _kind(j['live_round']),
    );

LeagueBracket parseLeagueBracket(Map<String, dynamic> j) => LeagueBracket(
  editionId: j['edition_id'] as String,
  players: [
    for (final p in (j['players'] as List).cast<Map<String, dynamic>>())
      LeaguePlayer(
        id: p['id'] as String,
        name: p['name'] as String,
        initial: p['initial'] as String,
        tint: _tint(p['tint']),
      ),
  ],
  rounds: [
    for (final r in (j['rounds'] as List).cast<Map<String, dynamic>>())
      LeagueRound(
        kind: _kind(r['kind']),
        status: _roundStatus(r['status']),
        startsAt: _time(r['starts_at']),
        endsAt: _time(r['ends_at']),
        matches: [
          for (final m in (r['matches'] as List).cast<Map<String, dynamic>>())
            LeagueMatch(
              winnerId: m['winner_id'] as String?,
              scoreA: (m['score_a'] as num?)?.toInt(),
              scoreB: (m['score_b'] as num?)?.toInt(),
            ),
        ],
      ),
  ],
  myId: j['my_id'] as String,
  championPrize:
      j['champion_prize'] == null
          ? null
          : parseLeaguePrize(j['champion_prize'] as Map<String, dynamic>),
  prizeClaimed: j['prize_claimed'] == true,
);
