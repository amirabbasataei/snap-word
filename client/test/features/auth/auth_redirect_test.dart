import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/router/app_router.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/party/party_routes.dart';

import 'auth_fakes.dart';

const _in = AuthAuthenticated(userId: 'u', username: 'n', coins: 1);
const _guest = AuthGuest();

String? go(String uri, AuthState auth, {Object? extra}) =>
    authRedirect(uri: Uri.parse(uri), extra: extra, authState: auth);

void main() {
  group('signed-in player on a login page', () {
    test('?return= is where they land', () {
      expect(go('/login?return=/friends', _in), '/friends');
      expect(go('/login?return=/daily', _in), '/daily');
      expect(go('/login?return=/lobby', _in), '/lobby');
    });

    test('without a target they land on Home', () {
      expect(go('/login', _in), '/home');
      expect(go('/register', _in), '/home');
    });

    test('the OTP page takes the target from its args', () {
      expect(
        go('/login/otp', _in, extra: otpArgs(returnPath: '/leaderboard')),
        '/leaderboard',
      );
      expect(go('/login/otp', _in, extra: otpArgs()), '/home');
    });

    test('a target that is not an in-app path is ignored', () {
      for (final bad in [
        '//evil.example',
        'https://evil.example',
        '/login',
        '/login/otp',
        '/register',
        '',
      ]) {
        expect(
          go('/login/otp', _in, extra: otpArgs(returnPath: bad)),
          '/home',
          reason: 'return=$bad',
        );
      }
    });
  });

  group('username-only account', () {
    const noPhone = AuthAuthenticated(
      userId: 'u',
      username: 'n',
      hasPhone: false,
    );

    test('may open the phone pages: that is how its number gets attached', () {
      expect(go('/login?return=/profile', noPhone), isNull);
      expect(go('/login/otp', noPhone, extra: otpArgs()), isNull);
    });

    test('a number-less account still reaches every online page', () {
      for (final p in ['/home', '/daily', '/friends', '/lobby', '/profile']) {
        expect(go(p, noPhone), isNull, reason: p);
      }
    });
  });

  group('guest', () {
    test('can open the login pages', () {
      expect(go('/login', _guest), isNull);
      expect(go('/login?return=/friends', _guest), isNull);
      expect(go('/login/otp', _guest, extra: otpArgs()), isNull);
    });

    test('the OTP page without args goes back to the phone page', () {
      expect(go('/login/otp', _guest), '/login');
      expect(go('/login/otp', _guest, extra: 'junk'), '/login');
    });

    // Every in-app door asks for a username first (`ensureAccount`); only a
    // stale deep link reaches the router, and it goes home, not to a phone page.
    test('a stale daily link sends a guest home', () {
      expect(go('/daily', _guest), '/home');
      expect(go('/daily/board', _guest), '/home');
      expect(go('/daily', const AuthInitial()), '/home');
    });

    test('solo, lobby and tabs are open to guests', () {
      for (final p in [
        '/home',
        '/friends',
        '/leaderboard',
        '/lobby',
        '/game',
      ]) {
        expect(go(p, _guest), isNull, reason: p);
      }
    });
  });

  test('a signed-in player can open everything else', () {
    for (final p in ['/home', '/daily', '/friends', '/profile']) {
      expect(go(p, _in), isNull, reason: p);
    }
  });

  group('group rooms', () {
    const args = PartyGameArgs('r1');

    test('the list is open to guests; a room and a game are not', () {
      expect(go('/rooms', _guest), isNull);
      expect(go('/rooms/r1', _guest), '/rooms');
      expect(go('/party-game', _guest, extra: args), '/rooms');
    });

    test('a signed-in player opens both', () {
      expect(go('/rooms/r1', _in), isNull);
      expect(go('/party-game', _in, extra: args), isNull);
    });

    test('a game without its args (a restored route) goes to the list', () {
      expect(go('/party-game', _in), '/rooms');
    });
  });

  group('Daily variants', () {
    test('a guest on a picked variant goes home; signing in keeps it', () {
      expect(go('/daily?variant=3', _guest), '/home');
      final login = '/login?return=${Uri.encodeComponent('/daily?variant=3')}';
      expect(go(login, _in), '/daily?variant=3');
    });

    test('dailyVariantFrom: a known variant, else classic', () {
      expect(dailyVariantFrom('2'), 2);
      expect(dailyVariantFrom('3'), 3);
      for (final raw in [null, '', '0', '4', 'x', '-1']) {
        expect(dailyVariantFrom(raw), 1, reason: '$raw');
      }
    });
  });
}
