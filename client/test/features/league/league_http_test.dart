import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/league/data/http_league_repository.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/data/league_repository.dart';

/// Answers requests from a table `METHOD path` → (status, json body) and
/// records what was asked.
class _Adapter implements HttpClientAdapter {
  final Map<String, (int, Object?)> routes;
  final List<String> calls = [];
  final List<Object?> bodies = [];

  _Adapter(this.routes);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = '${options.method} ${options.path}';
    calls.add(key);
    bodies.add(options.data);
    final hit = routes[key];
    if (hit == null) return ResponseBody.fromString('{}', 404);
    return ResponseBody.fromString(
      jsonEncode(hit.$2),
      hit.$1,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _edition = {
  'id': 'ed-1',
  'title': 'لیگ حذفی جمعه‌شب',
  'starts_at': '2030-01-04T21:00:00Z',
  'capacity': 16,
  'round_minutes': 30,
  'no_show_minutes': 5,
  'reminder_minutes_before': 10,
  'draw_minutes_before': 5,
  'free_entry': true,
  'rounds': [
    {
      'kind': 'round_of_16',
      'starts_at': '2030-01-04T21:00:00Z',
      'match_count': 8,
    },
    {
      'kind': 'quarter_final',
      'starts_at': '2030-01-04T21:30:00Z',
      'match_count': 4,
    },
    {
      'kind': 'semi_final',
      'starts_at': '2030-01-04T22:00:00Z',
      'match_count': 2,
    },
    {'kind': 'final', 'starts_at': '2030-01-04T22:30:00Z', 'match_count': 1},
  ],
  'prizes': [
    {'tier': 'champion', 'coins': 1000, 'charge_toman': 100000, 'badge': true},
    {'tier': 'finalist', 'coins': 500, 'badge': false},
    {'tier': 'semi_finalist', 'coins': 200, 'badge': true},
  ],
};

Map<String, Object?> _registration({
  String status = 'registered',
  bool waiting = false,
}) => {
  'edition': _edition,
  'status': status,
  'seats': [
    {'number': 1, 'initial': 'ن', 'tint': 'coral'},
    {'number': 2, 'initial': 'آ', 'tint': 'teal'},
  ],
  'my_seat': status == 'registered' ? 2 : null,
  'waiting_count': 3,
  'on_waiting_list': waiting,
  'reminder_on': true,
  'live_round': 'quarter_final',
};

Map<String, Object?> _bracket() => {
  'edition_id': 'ed-1',
  'players': [
    for (var i = 0; i < 16; i++)
      {'id': 'p$i', 'name': 'بازیکن$i', 'initial': 'ب', 'tint': 'amber'},
  ],
  'rounds': [
    for (var k = 0; k < 4; k++)
      {
        'kind':
            const ['round_of_16', 'quarter_final', 'semi_final', 'final'][k],
        'status': k == 0 ? 'done' : (k == 1 ? 'live' : 'upcoming'),
        'starts_at':
            '2030-01-04T2${k < 2 ? 1 : 2}:${(30 * k % 60).toString().padLeft(2, '0')}:00Z',
        'ends_at': '2030-01-04T22:00:00Z',
        'matches': [
          for (var j = 0; j < 8 >> k; j++)
            k == 0
                ? {'winner_id': 'p${2 * j}', 'score_a': 120, 'score_b': 90}
                : <String, Object?>{},
        ],
      },
  ],
  'my_id': 'p0',
  'champion_prize': {
    'tier': 'champion',
    'coins': 1000,
    'charge_toman': 100000,
    'badge': true,
  },
  'prize_claimed': true,
};

HttpLeagueRepository _repo(_Adapter a) =>
    HttpLeagueRepository(dio: Dio()..httpClientAdapter = a);

void main() {
  test('fetchRegistration parses the server shape into the models', () async {
    final a = _Adapter({
      'GET /api/v1/league': (200, {'data': _registration(waiting: true)}),
    });
    final r = (await _repo(a).fetchRegistration())!;
    expect(r.status, LeagueRegistrationStatus.registered);
    expect(r.mySeat, 2);
    expect(r.onWaitingList, isTrue);
    expect(r.waitingCount, 3);
    expect(r.reminderOn, isTrue);
    expect(r.liveRound, LeagueRoundKind.quarterFinal);
    expect(r.seats.map((s) => s.tint), [LeagueTint.coral, LeagueTint.teal]);
    final e = r.edition;
    expect(e.startsAt.toUtc(), DateTime.utc(2030, 1, 4, 21));
    expect(e.rounds.map((x) => x.kind), LeagueRoundKind.values);
    expect(e.prizes.first.chargeToman, 100000);
    expect(e.prizes[2].tier, LeaguePrizeTier.semiFinalist);
    expect(e.freeEntry, isTrue);
  });

  test('no league is a null, not an error', () async {
    final a = _Adapter({
      'GET /api/v1/league': (200, {'data': null}),
      'GET /api/v1/league/bracket': (200, {'data': null}),
    });
    expect(await _repo(a).fetchRegistration(), isNull);
    expect(await _repo(a).fetchBracket(), isNull);
  });

  test('the status strings map one to one', () async {
    for (final (s, want) in [
      ('open', LeagueRegistrationStatus.open),
      ('full', LeagueRegistrationStatus.full),
      ('closed', LeagueRegistrationStatus.closed),
      ('needs_verification', LeagueRegistrationStatus.needsVerification),
    ]) {
      final a = _Adapter({
        'GET /api/v1/league': (200, {'data': _registration(status: s)}),
      });
      expect((await _repo(a).fetchRegistration())!.status, want, reason: s);
    }
  });

  test('actions hit the right method and path', () async {
    final ok = (200, {'data': _registration()});
    final a = _Adapter({
      'POST /api/v1/league/register': ok,
      'DELETE /api/v1/league/register': ok,
      'POST /api/v1/league/waiting': ok,
      'PUT /api/v1/league/reminder': ok,
    });
    final repo = _repo(a);
    await repo.register();
    await repo.cancelRegistration();
    await repo.joinWaitingList();
    await repo.setReminder(false);
    expect(a.calls, [
      'POST /api/v1/league/register',
      'DELETE /api/v1/league/register',
      'POST /api/v1/league/waiting',
      'PUT /api/v1/league/reminder',
    ]);
    expect(a.bodies.last, {'on': false});
  });

  test('fetchBracket and claimPrize parse the bracket', () async {
    final a = _Adapter({
      'GET /api/v1/league/bracket': (200, {'data': _bracket()}),
      'POST /api/v1/league/prize/claim': (200, {'data': _bracket()}),
    });
    final b = (await _repo(a).fetchBracket())!;
    expect(b.players, hasLength(16));
    expect(b.rounds.map((r) => r.matches.length), [8, 4, 2, 1]);
    expect(b.rounds[0].status, LeagueRoundStatus.done);
    expect(b.rounds[1].status, LeagueRoundStatus.live);
    expect(b.rounds[0].matches.first.winnerId, 'p0');
    expect(b.rounds[0].matches.first.scoreA, 120);
    expect(b.rounds[1].matches.first.decided, isFalse);
    expect(b.stage, 1);
    expect(b.live, isTrue);
    expect(b.prizeClaimed, isTrue);
    expect(b.championPrize?.coins, 1000);
    expect((await _repo(a).claimPrize()).prizeClaimed, isTrue);
  });

  test('joinMyMatch returns the room id', () async {
    final a = _Adapter({
      'POST /api/v1/league/match/join': (
        200,
        {
          'data': {'room_id': 'room-9'},
        },
      ),
    });
    expect(await _repo(a).joinMyMatch(), 'room-9');
  });

  test(
    'a server error code becomes the Persian message, never server text',
    () async {
      final a = _Adapter({
        'POST /api/v1/league/register': (
          409,
          {
            'error': {'code': 'league_full', 'message': 'all seats are taken'},
          },
        ),
        'POST /api/v1/league/match/join': (
          409,
          {
            'error': {'code': 'league_late', 'message': 'late'},
          },
        ),
      });
      final repo = _repo(a);
      await expectLater(
        repo.register(),
        throwsA(
          isA<LeagueException>()
              .having((e) => e.code, 'code', 'league_full')
              .having((e) => e.message, 'message', 'ظرفیت لیگ پر شده'),
        ),
      );
      await expectLater(
        repo.joinMyMatch(),
        throwsA(
          isA<LeagueException>().having(
            (e) => e.message,
            'message',
            'وقت ورود به این بازی تموم شده',
          ),
        ),
      );
    },
  );

  test('an unreachable server is the network message', () async {
    final dio = Dio()..httpClientAdapter = _ThrowingAdapter();
    await expectLater(
      HttpLeagueRepository(dio: dio).fetchRegistration(),
      throwsA(
        isA<LeagueException>().having((e) => e.code, 'code', 'network_error'),
      ),
    );
  });
}

class _ThrowingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );

  @override
  void close({bool force = false}) {}
}
