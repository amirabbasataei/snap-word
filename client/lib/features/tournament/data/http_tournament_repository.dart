import 'package:dio/dio.dart';
import 'package:wordchain/core/network/api_endpoints.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';

/// The real [TournamentRepository]: REST calls to `/api/v1/tournament/*`. The server's
/// JSON is exactly the shape of the models, so this only parses it.
class HttpTournamentRepository implements TournamentRepository {
  final Dio _dio;

  HttpTournamentRepository({required Dio dio}) : _dio = dio;

  /// Runs [call]; a failed request becomes a [TournamentException] whose message
  /// is the Persian text of the server's error code, never the server's text.
  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      final code = apiErrorCode(e);
      throw TournamentException(code: code, message: errorMessageFor(code));
    } on TournamentException {
      rethrow;
    } catch (_) {
      throw const TournamentException(
        code: unknownErrorCode,
        message: genericErrorMessage,
      );
    }
  }

  Future<Object?> _data(Future<Response<Map<String, dynamic>>> req) async {
    final res = await req;
    return res.data?['data'];
  }

  static const _malformed = TournamentException(
    code: unknownErrorCode,
    message: genericErrorMessage,
  );

  TournamentRegistration _registration(Object? data) {
    if (data is! Map<String, dynamic>) throw _malformed;
    return parseTournamentRegistration(data);
  }

  @override
  Future<TournamentOverview> fetchOverview() => _guard(() async {
    final data = await _data(
      _dio.get<Map<String, dynamic>>(ApiEndpoints.tournaments),
    );
    if (data is! Map<String, dynamic>) throw _malformed;
    return parseTournamentOverview(data);
  });

  @override
  Future<TournamentRegistration?> fetchRegistration(String id) =>
      _guard(() async {
        final data = await _data(
          _dio.get<Map<String, dynamic>>(ApiEndpoints.tournament(id)),
        );
        return data == null ? null : _registration(data);
      });

  @override
  Future<TournamentRegistration> register(String id) => _guard(
    () async => _registration(
      await _data(
        _dio.post<Map<String, dynamic>>(ApiEndpoints.tournamentRegister(id)),
      ),
    ),
  );

  @override
  Future<TournamentRegistration> cancelRegistration(String id) => _guard(
    () async => _registration(
      await _data(
        _dio.delete<Map<String, dynamic>>(ApiEndpoints.tournamentRegister(id)),
      ),
    ),
  );

  @override
  Future<TournamentRegistration> joinWaitingList(String id) => _guard(
    () async => _registration(
      await _data(
        _dio.post<Map<String, dynamic>>(ApiEndpoints.tournamentWaiting(id)),
      ),
    ),
  );

  @override
  Future<TournamentRegistration> setReminder(String id, bool on) => _guard(
    () async => _registration(
      await _data(
        _dio.put<Map<String, dynamic>>(
          ApiEndpoints.tournamentReminder(id),
          data: {'on': on},
        ),
      ),
    ),
  );

  @override
  Future<TournamentBracket?> fetchBracket(String id) => _guard(() async {
    final data = await _data(
      _dio.get<Map<String, dynamic>>(ApiEndpoints.tournamentBracket(id)),
    );
    return data is Map<String, dynamic> ? parseTournamentBracket(data) : null;
  });

  @override
  Future<String> joinMyMatch(String id) => _guard(() async {
    final data = await _data(
      _dio.post<Map<String, dynamic>>(ApiEndpoints.tournamentMatchJoin(id)),
    );
    final room = data is Map<String, dynamic> ? data['room_id'] : null;
    if (room is! String || room.isEmpty) throw _malformed;
    return room;
  });

  @override
  Future<TournamentBracket> claimPrize(String id) => _guard(() async {
    final data = await _data(
      _dio.post<Map<String, dynamic>>(ApiEndpoints.tournamentPrizeClaim(id)),
    );
    if (data is! Map<String, dynamic>) throw _malformed;
    return parseTournamentBracket(data);
  });
}
// ─── JSON → models (pure, tested without a network) ─────────────────────────

TournamentTint _tint(Object? v) => switch (v) {
  'coral' => TournamentTint.coral,
  'teal' => TournamentTint.teal,
  'amber' => TournamentTint.amber,
  _ => TournamentTint.indigo,
};

TournamentPrizeTier _tier(Object? v) => switch (v) {
  'finalist' => TournamentPrizeTier.finalist,
  'semi_finalist' => TournamentPrizeTier.semiFinalist,
  _ => TournamentPrizeTier.champion,
};

TournamentRegistrationStatus _status(Object? v) => switch (v) {
  'registered' => TournamentRegistrationStatus.registered,
  'full' => TournamentRegistrationStatus.full,
  'closed' => TournamentRegistrationStatus.closed,
  'needs_verification' => TournamentRegistrationStatus.needsVerification,
  'finished' => TournamentRegistrationStatus.finished,
  _ => TournamentRegistrationStatus.open,
};

TournamentRoundStatus _roundStatus(Object? v) => switch (v) {
  'live' => TournamentRoundStatus.live,
  'done' => TournamentRoundStatus.done,
  _ => TournamentRoundStatus.upcoming,
};

DateTime _time(Object? v) => DateTime.parse(v as String).toLocal();

TournamentPrize parseTournamentPrize(Map<String, dynamic> j) => TournamentPrize(
  tier: _tier(j['tier']),
  coins: (j['coins'] as num?)?.toInt() ?? 0,
  dataGb: (j['data_gb'] as num?)?.toInt(),
  badge: j['badge'] == true,
);

TournamentEdition parseTournamentEdition(Map<String, dynamic> j) =>
    TournamentEdition(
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
          TournamentRoundInfo(
            size: (r['size'] as num).toInt(),
            startsAt: _time(r['starts_at']),
            matchCount: (r['match_count'] as num).toInt(),
          ),
      ],
      prizes: [
        for (final p in (j['prizes'] as List).cast<Map<String, dynamic>>())
          parseTournamentPrize(p),
      ],
    );

TournamentRegistration parseTournamentRegistration(Map<String, dynamic> j) =>
    TournamentRegistration(
      edition: parseTournamentEdition(j['edition'] as Map<String, dynamic>),
      status: _status(j['status']),
      seats: [
        for (final s in (j['seats'] as List).cast<Map<String, dynamic>>())
          TournamentSeat(
            number: (s['number'] as num).toInt(),
            initial: s['initial'] as String,
            tint: _tint(s['tint']),
          ),
      ],
      mySeat: (j['my_seat'] as num?)?.toInt(),
      waitingCount: (j['waiting_count'] as num?)?.toInt() ?? 0,
      onWaitingList: j['on_waiting_list'] == true,
      reminderOn: j['reminder_on'] == true,
      liveRound: (j['live_round'] as num?)?.toInt(),
      champion: _optionalPlayer(j['champion']),
    );

TournamentPlayer parseTournamentPlayer(Map<String, dynamic> p) =>
    TournamentPlayer(
      id: p['id'] as String,
      name: p['name'] as String,
      initial: p['initial'] as String,
      tint: _tint(p['tint']),
    );

TournamentPlayer? _optionalPlayer(Object? v) =>
    v is Map<String, dynamic> ? parseTournamentPlayer(v) : null;

TournamentSummary parseTournamentSummary(Map<String, dynamic> j) =>
    TournamentSummary(
      edition: parseTournamentEdition(j['edition'] as Map<String, dynamic>),
      status: _status(j['status']),
      seated: (j['seated'] as num?)?.toInt() ?? 0,
      mySeat: (j['my_seat'] as num?)?.toInt(),
      onWaitingList: j['on_waiting_list'] == true,
      liveRound: (j['live_round'] as num?)?.toInt(),
      drawn: j['drawn'] == true,
      champion: _optionalPlayer(j['champion']),
    );

TournamentOverview parseTournamentOverview(Map<String, dynamic> j) {
  List<TournamentSummary> list(Object? v) => [
    for (final s in ((v as List?) ?? const []).cast<Map<String, dynamic>>())
      parseTournamentSummary(s),
  ];
  return TournamentOverview(
    active: list(j['active']),
    completed: list(j['completed']),
  );
}

TournamentBracket parseTournamentBracket(
  Map<String, dynamic> j,
) => TournamentBracket(
  editionId: j['edition_id'] as String,
  title: j['title'] as String? ?? '',
  players: [
    for (final p in (j['players'] as List).cast<Map<String, dynamic>>())
      parseTournamentPlayer(p),
  ],
  rounds: [
    for (final r in (j['rounds'] as List).cast<Map<String, dynamic>>())
      TournamentRound(
        size: (r['size'] as num).toInt(),
        status: _roundStatus(r['status']),
        startsAt: _time(r['starts_at']),
        endsAt: _time(r['ends_at']),
        matches: [
          for (final m in (r['matches'] as List).cast<Map<String, dynamic>>())
            TournamentMatch(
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
          : parseTournamentPrize(j['champion_prize'] as Map<String, dynamic>),
  prizeClaimed: j['prize_claimed'] == true,
);
