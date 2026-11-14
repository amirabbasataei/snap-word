import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';

/// Answers each path with a canned status + body and records the requests.
class _Adapter implements HttpClientAdapter {
  final Map<String, (int, Object)> routes;
  final calls = <String>[];
  final bodies = <String, Object?>{};

  _Adapter(this.routes);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    calls.add(path);
    bodies[path] = options.data;
    final hit = routes.entries.firstWhere(
      (e) => path.endsWith(e.key),
      orElse: () => const MapEntry('', (500, {})),
    );
    final (status, body) = hit.value;
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object> _session({
  String user = 'u1',
  String name = 'sara',
  bool hasPhone = false,
  int coins = 0,
}) => {
  'data': {
    'access_token': 'acc-$user',
    'refresh_token': 'ref-$user',
    'user_id': user,
    'username': name,
    'coins': coins,
    'has_phone': hasPhone,
  },
};

Future<(AuthRepository, _Adapter)> _repo(
  Map<String, (int, Object)> routes, [
  Map<String, Object> prefs = const {},
]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final adapter = _Adapter(routes);
  final repo = AuthRepository(
    dio: Dio()..httpClientAdapter = adapter,
    prefs: await SharedPreferences.getInstance(),
  );
  return (repo, adapter);
}

void main() {
  test('a username-only signup stores the session and has no phone', () async {
    final (repo, adapter) = await _repo({
      '/auth/username-account': (200, _session(coins: 50)),
    });
    final r = await repo.createUsernameAccount('sara');

    expect(adapter.bodies['/api/v1/auth/username-account'], {
      'username': 'sara',
    });
    expect(r.hasPhone, isFalse);
    expect(r.isNewUser, isTrue);
    expect(r.coins, 50);
    expect(repo.storedUserId, 'u1');
    expect(repo.storedUsername, 'sara');
    expect(repo.hasRefreshToken, isTrue);
    expect(repo.storedHasPhone, isFalse);
  });

  test('a rejected username is a Persian AuthException', () async {
    final (repo, _) = await _repo({
      '/auth/username-account': (
        409,
        {
          'error': {'code': 'username_taken', 'message': 'x'},
        },
      ),
    });
    await expectLater(
      repo.createUsernameAccount('sara'),
      throwsA(
        isA<AuthException>()
            .having((e) => e.code, 'code', 'username_taken')
            .having((e) => e.message, 'message', contains('نام کاربری')),
      ),
    );
    expect(repo.hasAccessToken, isFalse);
  });

  test(
    'a session stored before username accounts counts as having a phone',
    () async {
      final (repo, _) = await _repo({}, {
        'jwt_access_token': 'a',
        'user_id': 'u',
        'username': 'old',
      });
      expect(repo.storedHasPhone, isTrue);
    },
  );

  test('verifying a phone for a username-only account renews the token first, '
      'then stores has_phone and the gift', () async {
    final (repo, adapter) = await _repo(
      {
        '/auth/refresh': (200, _session(hasPhone: false)),
        '/auth/verify-otp': (
          200,
          {
            'data': {
              ..._session(hasPhone: true, coins: 80)['data'] as Map,
              'is_new_user': true,
              'gift_coins': 0,
            },
          },
        ),
      },
      {
        'jwt_access_token': 'stale',
        'jwt_refresh_token': 'ref-u1',
        'user_id': 'u1',
        'username': 'sara',
        'has_phone': false,
      },
    );
    final r = await repo.verifyOtp(phone: '09121112233', code: '1111');

    expect(adapter.calls, ['/api/v1/auth/refresh', '/api/v1/auth/verify-otp']);
    expect(r.hasPhone, isTrue);
    expect(r.coins, 80);
    expect(r.giftCoins, 0);
    expect(repo.storedHasPhone, isTrue);
    expect(repo.storedUserId, 'u1');
  });

  test('a phone account is not refreshed before verifying', () async {
    final (repo, adapter) = await _repo(
      {'/auth/verify-otp': (200, _session(hasPhone: true))},
      {'jwt_refresh_token': 'ref', 'has_phone': true},
    );
    await repo.verifyOtp(phone: '09121112233', code: '1111');
    expect(adapter.calls, ['/api/v1/auth/verify-otp']);
  });

  test(
    'the gift defaults to the whole balance when the server omits it',
    () async {
      final (repo, _) = await _repo({
        '/auth/verify-otp': (200, _session(hasPhone: true, coins: 150)),
      });
      final r = await repo.verifyOtp(phone: '09121112233', code: '1111');
      expect(r.giftCoins, 150);
    },
  );

  test('logout forgets has_phone', () async {
    final (repo, _) = await _repo({
      '/auth/username-account': (200, _session()),
    });
    await repo.createUsernameAccount('sara');
    await repo.logout();
    expect(repo.storedHasPhone, isTrue);
    expect(repo.storedUserId, isNull);
  });
}
