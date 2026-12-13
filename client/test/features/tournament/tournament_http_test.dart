import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/tournament/data/http_tournament_repository.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';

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
  'title': 'تورنمنت جمعه‌شب',
  'starts_at': '2030-01-04T21:00:00Z',
  'capacity': 16,
  'round_minutes': 30,
  'no_show_minutes': 5,
  'reminder_minutes_before': 10,
  'draw_minutes_before': 5,
  'free_entry': true,
  'rounds': [
    {'size': 16, 'starts_at': '2030-01-04T21:00:00Z', 'match_count': 8},
    {'size': 8, 'starts_at': '2030-01-04T21:30:00Z', 'match_count': 4},
    {'size': 4, 'starts_at': '2030-01-04T22:00:00Z', 'match_count': 2},
    {'size': 2, 'starts_at': '2030-01-04T22:30:00Z', 'match_count': 1},
  ],
  'prizes': [
    {'tier': 'champion', 'coins': 1000, 'data_gb': 30, 'badge': true},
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
  'live_round': 8,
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
        'size': 16 >> k,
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
    'data_gb': 30,
    'badge': true,
  },
  'prize_claimed': true,
};

HttpTournamentRepository _repo(_Adapter a) =>
    HttpTournamentRepository(dio: Dio()..httpClientAdapter = a);

void main() {
  test('fetchRegistration parses the server shape into the models', () async {
    final a = _Adapter({
      'GET /api/v1/tournaments/ed-1': (
        200,
        {'data': _registration(waiting: true)},
      ),
    });
    final r = (await _repo(a).fetchRegistration('ed-1'))!;
    expect(r.status, TournamentRegistrationStatus.registered);
    expect(r.mySeat, 2);
    expect(r.onWaitingList, isTrue);
    expect(r.waitingCount, 3);
    expect(r.reminderOn, isTrue);
    expect(r.liveRound, 8);
    expect(r.seats.map((s) => s.tint), [
      TournamentTint.coral,
      TournamentTint.teal,
    ]);
    final e = r.edition;
    expect(e.startsAt.toUtc(), DateTime.utc(2030, 1, 4, 21));
    expect(e.rounds.map((x) => x.size), [16, 8, 4, 2]);
    expect(e.prizes.first.dataGb, 30);
    expect(e.prizes[2].tier, TournamentPrizeTier.semiFinalist);
    expect(e.freeEntry, isTrue);
  });

  test('no tournament is a null, not an error', () async {
    final a = _Adapter({
      'GET /api/v1/tournaments/ed-1': (200, {'data': null}),
      'GET /api/v1/tournaments/ed-1/bracket': (200, {'data': null}),
    });
    expect(await _repo(a).fetchRegistration('ed-1'), isNull);
    expect(await _repo(a).fetchBracket('ed-1'), isNull);
  });

  test('the status strings map one to one', () async {
    for (final (s, want) in [
      ('open', TournamentRegistrationStatus.open),
      ('full', TournamentRegistrationStatus.full),
      ('closed', TournamentRegistrationStatus.closed),
      ('needs_verification', TournamentRegistrationStatus.needsVerification),
      ('finished', TournamentRegistrationStatus.finished),
    ]) {
      final a = _Adapter({
        'GET /api/v1/tournaments/ed-1': (
          200,
          {'data': _registration(status: s)},
        ),
      });
      expect(
        (await _repo(a).fetchRegistration('ed-1'))!.status,
        want,
        reason: s,
      );
    }
  });

  test('actions hit the right method and path', () async {
    final ok = (200, {'data': _registration()});
    final a = _Adapter({
      'POST /api/v1/tournaments/ed-1/register': ok,
      'DELETE /api/v1/tournaments/ed-1/register': ok,
      'POST /api/v1/tournaments/ed-1/waiting': ok,
      'PUT /api/v1/tournaments/ed-1/reminder': ok,
    });
    final repo = _repo(a);
    await repo.register('ed-1');
    await repo.cancelRegistration('ed-1');
    await repo.joinWaitingList('ed-1');
    await repo.setReminder('ed-1', false);
    expect(a.calls, [
      'POST /api/v1/tournaments/ed-1/register',
      'DELETE /api/v1/tournaments/ed-1/register',
      'POST /api/v1/tournaments/ed-1/waiting',
      'PUT /api/v1/tournaments/ed-1/reminder',
    ]);
    expect(a.bodies.last, {'on': false});
  });

  test('fetchBracket and claimPrize parse the bracket', () async {
    final a = _Adapter({
      'GET /api/v1/tournaments/ed-1/bracket': (200, {'data': _bracket()}),
      'POST /api/v1/tournaments/ed-1/prize/claim': (200, {'data': _bracket()}),
    });
    final b = (await _repo(a).fetchBracket('ed-1'))!;
    expect(b.players, hasLength(16));
    expect(b.rounds.map((r) => r.matches.length), [8, 4, 2, 1]);
    expect(b.rounds[0].status, TournamentRoundStatus.done);
    expect(b.rounds[1].status, TournamentRoundStatus.live);
    expect(b.rounds[0].matches.first.winnerId, 'p0');
    expect(b.rounds[0].matches.first.scoreA, 120);
    expect(b.rounds[1].matches.first.decided, isFalse);
    expect(b.stage, 1);
    expect(b.live, isTrue);
    expect(b.prizeClaimed, isTrue);
    expect(b.championPrize?.coins, 1000);
    expect((await _repo(a).claimPrize('ed-1')).prizeClaimed, isTrue);
  });

  test('fetchOverview parses the tab: active and finished nights', () async {
    final a = _Adapter({
      'GET /api/v1/tournaments': (
        200,
        {
          'data': {
            'active': [
              {
                'edition': _edition,
                'status': 'registered',
                'seated': 9,
                'my_seat': 4,
                'drawn': false,
              },
            ],
            'completed': [
              {
                'edition': _edition,
                'status': 'finished',
                'seated': 16,
                'drawn': true,
                'champion': {
                  'id': 'p1',
                  'name': 'علی',
                  'initial': 'ع',
                  'tint': 'teal',
                },
              },
            ],
          },
        },
      ),
    });
    final o = await _repo(a).fetchOverview();
    expect(o.active.single.mySeat, 4);
    expect(o.active.single.seated, 9);
    expect(o.active.single.champion, isNull);
    expect(o.completed.single.status, TournamentRegistrationStatus.finished);
    expect(o.completed.single.drawn, isTrue);
    expect(o.completed.single.champion?.name, 'علی');
  });

  test('joinMyMatch returns the room id', () async {
    final a = _Adapter({
      'POST /api/v1/tournaments/ed-1/match/join': (
        200,
        {
          'data': {'room_id': 'room-9'},
        },
      ),
    });
    expect(await _repo(a).joinMyMatch('ed-1'), 'room-9');
  });

  test(
    'a server error code becomes the Persian message, never server text',
    () async {
      final a = _Adapter({
        'POST /api/v1/tournaments/ed-1/register': (
          409,
          {
            'error': {
              'code': 'tournament_full',
              'message': 'all seats are taken',
            },
          },
        ),
        'POST /api/v1/tournaments/ed-1/match/join': (
          409,
          {
            'error': {'code': 'tournament_late', 'message': 'late'},
          },
        ),
      });
      final repo = _repo(a);
      await expectLater(
        repo.register('ed-1'),
        throwsA(
          isA<TournamentException>()
              .having((e) => e.code, 'code', 'tournament_full')
              .having((e) => e.message, 'message', 'ظرفیت تورنمنت پر شده'),
        ),
      );
      await expectLater(
        repo.joinMyMatch('ed-1'),
        throwsA(
          isA<TournamentException>().having(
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
      HttpTournamentRepository(dio: dio).fetchRegistration('ed-1'),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.code,
          'code',
          'network_error',
        ),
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
