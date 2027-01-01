import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/core/services/eitaa/eitaa_web_app.dart';
import 'package:wordchain/core/services/sync_service.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';
import 'package:wordchain/features/auth/view/auth_gate.dart';
import 'package:wordchain/features/auth/view/widgets/username_account_dialog.dart';

class _Sync extends Fake implements SyncService {
  @override
  Future<void> sync() async {}
}

class _Eitaa extends Fake implements EitaaWebApp {
  @override
  String initData;
  _Eitaa(this.initData);
}

/// Answers `/auth/eitaa` like the server and remembers what it was sent.
class _Server implements HttpClientAdapter {
  Object? failure; // an error code, or a DioExceptionType
  final sent = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    expect(options.uri.path, '/api/v1/auth/eitaa');
    final initData = (options.data as Map)['init_data'] as String;
    sent.add(initData);
    final f = failure;
    if (f is DioExceptionType) {
      throw DioException(requestOptions: options, type: f);
    }
    final id = eitaaUserId(initData);
    return ResponseBody.fromString(
      jsonEncode(
        f != null
            ? {
              'error': {'code': f, 'message': 'x'},
            }
            : {
              'data': {
                'access_token': _jwt(900),
                'refresh_token': _jwt(30 * 86400),
                'user_id': 'user-$id',
                'username': 'Player$id',
                'coins': 50,
                'is_new_user': true,
                'gift_coins': 50,
                'has_phone': false,
              },
            },
      ),
      f != null ? 400 : 200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String _jwt(int secondsLeft) {
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + secondsLeft;
  return 'h.${base64Url.encode(utf8.encode(jsonEncode({'exp': exp})))}.s';
}

String _initData(int id) =>
    'auth_date=1&user=${Uri.encodeComponent('{"id":$id,"first_name":"سارا"}')}&hash=ab';

void main() {
  late _Server server;
  late SharedPreferences prefs;

  Future<AuthCubit> open(String initData, {Map<String, Object>? stored}) async {
    if (stored != null) SharedPreferences.setMockInitialValues(stored);
    prefs = await SharedPreferences.getInstance();
    final dio = Dio(BaseOptions(baseUrl: 'https://x.test'))
      ..httpClientAdapter = server;
    final cubit = AuthCubit(
      authRepository: AuthRepository(dio: dio, prefs: prefs),
      syncService: _Sync(),
      eitaa: _Eitaa(initData),
    );
    await cubit.init();
    return cubit;
  }

  Map<String, Object> session(int? eitaaId, {int days = 30}) => {
    'jwt_access_token': _jwt(60),
    'jwt_refresh_token': _jwt(days * 86400),
    'user_id': 'stored',
    'username': 'stored_name',
    'coins': 7,
    'has_phone': false,
    if (eitaaId != null) 'eitaa_user_id': eitaaId,
  };

  String? userOf(AuthCubit c) => switch (c.state) {
    AuthAuthenticated(:final userId) => userId,
    _ => null,
  };

  setUp(() => server = _Server());

  test('reads the player id out of init data, or nothing', () {
    expect(eitaaUserId(_initData((1 << 51) + 7)), (1 << 51) + 7);
    for (final bad in [
      '',
      'user=',
      'user=x',
      'user=%7B%7D',
      'user=%5B%5D',
      '%',
    ]) {
      expect(eitaaUserId(bad), isNull, reason: bad);
    }
  });

  group('at the start', () {
    test('a new player is signed in with the data untouched', () async {
      final auth = await open(_initData(5), stored: {});
      expect(userOf(auth), 'user-5');
      expect(server.sent, [_initData(5)]);
      expect(prefs.getInt('eitaa_user_id'), 5);
    });

    test('their own stored session needs no request', () async {
      final auth = await open(_initData(5), stored: session(5));
      expect(userOf(auth), 'stored');
      expect(server.sent, isEmpty);
    });

    test('a session that ends within a day is renewed', () async {
      final auth = await open(_initData(5), stored: session(5, days: 1));
      expect(userOf(auth), 'user-5');
    });

    test("another player's session is never used", () async {
      for (final owner in [6, null]) {
        final auth = await open(_initData(5), stored: session(owner));
        expect(userOf(auth), 'user-5', reason: '$owner');
      }
      server.failure = DioExceptionType.connectionError;
      final offline = await open(_initData(5), stored: session(6));
      expect(offline.state, const AuthGuest());
      expect(prefs.getString('jwt_refresh_token'), isNull);
    });

    test('a refusal opens the game for a guest', () async {
      server.failure = 'eitaa_unavailable';
      final auth = await open(_initData(5), stored: {});
      expect(auth.state, const AuthGuest());
    });

    test('opened outside Eitaa it asks the server nothing', () async {
      final auth = await open('', stored: {});
      expect(auth.state, const AuthGuest());
      expect(server.sent, isEmpty);
    });
  });

  group('an online door', () {
    setUp(() {
      PlatformFeatures.debugIsWeb = true;
      PlatformFeatures.debugEitaa = true;
    });
    tearDown(() {
      PlatformFeatures.debugIsWeb = null;
      PlatformFeatures.debugEitaa = null;
      return GetIt.I.reset();
    });

    // The whole call runs in real time: a request never ends in the test clock.
    Future<bool?> knock(WidgetTester tester, AuthCubit auth) async {
      GetIt.I.registerSingleton<AuthCubit>(auth);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (c) {
              context = c;
              return const Scaffold();
            },
          ),
        ),
      );
      return tester.runAsync(() => ensureAccount(context, returnTo: '/lobby'));
    }

    testWidgets('tries the sign-in again, with no dialog', (tester) async {
      late AuthCubit auth;
      await tester.runAsync(() async {
        server.failure = DioExceptionType.connectionError;
        auth = await open(_initData(5), stored: {});
        server.failure = null;
      });
      expect(await knock(tester, auth), isTrue);
      await tester.pump();
      expect(userOf(auth), 'user-5');
      expect(find.byType(UsernameAccountDialog), findsNothing);
    });

    testWidgets('says what to do when the data is too old', (tester) async {
      late AuthCubit auth;
      await tester.runAsync(() async {
        server.failure = 'eitaa_data_expired';
        auth = await open(_initData(5), stored: {});
      });
      expect(await knock(tester, auth), isFalse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('خیلی وقته بازش کردی، برنامک رو ببند و دوباره باز کن'),
        findsOneWidget,
      );
      ZToast.dismiss();
      await tester.pumpAndSettle();
    });
  });
}
