import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';
import 'package:wordchain/features/auth/view/auth_gate.dart';

import 'auth_fakes.dart';

const _title = 'اسمت چیه؟';

void main() {
  late FakeAuth auth;
  late List<String> visited;
  bool? gateResult;
  bool? phoneResult;

  setUp(() {
    auth = registerAuth();
    visited = [];
    gateResult = null;
    phoneResult = null;
  });
  tearDown(unregisterAuth);

  Future<void> pumpHome(WidgetTester tester) async {
    // Tall enough that the whole dialog is on screen.
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder:
              (_, _) => Scaffold(
                body: Builder(
                  builder:
                      (context) => Column(
                        children: [
                          TextButton(
                            onPressed: () async {
                              gateResult = await ensureAccount(
                                context,
                                returnTo: '/lobby',
                              );
                            },
                            child: const Text('online'),
                          ),
                          TextButton(
                            onPressed:
                                () =>
                                    phoneResult = ensurePhone(
                                      context,
                                      returnTo: '/profile',
                                    ),
                            child: const Text('buy'),
                          ),
                        ],
                      ),
                ),
              ),
        ),
        GoRoute(
          path: '/login',
          builder: (_, s) {
            visited.add(s.uri.toString());
            return const Scaffold(body: Text('page:login'));
          },
        ),
      ],
    );
    await tester.pumpWidget(loginApp(router));
  }

  Future<void> open(WidgetTester tester) async {
    await pumpHome(tester);
    await tester.tap(find.text('online'));
    await tester.pumpAndSettle();
  }

  Finder field() => find.byType(TextField);

  testWidgets('a guest sees the dialog; a username makes the account', (
    tester,
  ) async {
    await open(tester);
    expect(find.text(_title), findsOneWidget);

    await tester.enterText(field(), 'sara_wc');
    await tester.pump();
    await tester.tap(find.text('شروع'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(auth.createdUsernames, ['sara_wc']);
    // The welcome coins are announced.
    expect(find.text('خوش اومدی! ۵۰ سکه هدیه گرفتی'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 6));
    expect(auth.state, isA<AuthAuthenticated>());
    expect((auth.state as AuthAuthenticated).hasPhone, isFalse);
    expect(find.text(_title), findsNothing);
    expect(gateResult, isTrue);
    expect(visited, isEmpty);
  });

  testWidgets('start stays off until the name is valid', (tester) async {
    await open(tester);
    await tester.enterText(field(), 'ab');
    await tester.pump();
    await tester.tap(find.text('شروع'));
    await tester.pump();
    expect(auth.createdUsernames, isEmpty);

    await tester.enterText(field(), 'abc');
    await tester.pump();
    await tester.tap(find.text('شروع'));
    await tester.pumpAndSettle();
    expect(auth.createdUsernames, ['abc']);
  });

  testWidgets('a username that is taken says so and keeps the dialog', (
    tester,
  ) async {
    auth.createAnswers.add(authError('username_taken'));
    await open(tester);
    await tester.enterText(field(), 'taken_one');
    await tester.pump();
    await tester.tap(find.text('شروع'));
    await tester.pumpAndSettle();

    expect(find.text('این نام کاربری قبلاً گرفته شده'), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(auth.state, isA<AuthGuest>());
    expect(gateResult, isNull);
  });

  testWidgets('no network shows the network message', (tester) async {
    auth.createAnswers.add(const NetworkException('x'));
    await open(tester);
    await tester.enterText(field(), 'someone');
    await tester.pump();
    await tester.tap(find.text('شروع'));
    await tester.pumpAndSettle();

    expect(find.text(_title), findsOneWidget);
    expect(auth.state, isA<AuthGuest>());
  });

  testWidgets('بی‌خیال closes it without an account', (tester) async {
    await open(tester);
    await tester.tap(find.text('بی‌خیال'));
    await tester.pumpAndSettle();

    expect(find.text(_title), findsNothing);
    expect(gateResult, isFalse);
    expect(auth.createdUsernames, isEmpty);
    expect(visited, isEmpty);
  });

  testWidgets('«وارد شو» goes to the phone sign-in and returns to the page', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('قبلاً ثبت‌نام کردی؟ وارد شو'));
    await tester.pumpAndSettle();

    expect(gateResult, isFalse);
    expect(visited, ['/login?return=%2Flobby']);
    expect(auth.createdUsernames, isEmpty);
  });

  testWidgets('a signed-in player skips the dialog', (tester) async {
    auth.emitState(const AuthAuthenticated(userId: 'u', username: 'n'));
    await pumpHome(tester);
    await tester.tap(find.text('online'));
    await tester.pumpAndSettle();

    expect(find.text(_title), findsNothing);
    expect(gateResult, isTrue);
  });

  group('ensurePhone (buying)', () {
    testWidgets('an account with a phone goes straight on', (tester) async {
      auth.emitState(const AuthAuthenticated(userId: 'u', username: 'n'));
      await pumpHome(tester);
      await tester.tap(find.text('buy'));
      await tester.pumpAndSettle();

      expect(phoneResult, isTrue);
      expect(visited, isEmpty);
    });

    testWidgets(
      'a username-only account is told why and sent to the phone page',
      (tester) async {
        auth.emitState(
          const AuthAuthenticated(userId: 'u', username: 'n', hasPhone: false),
        );
        await pumpHome(tester);
        await tester.tap(find.text('buy'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(phoneResult, isFalse);
        expect(
          find.text('برای خرید باید شمارهٔ موبایلت رو ثبت کنی'),
          findsOneWidget,
        );
        await tester.pumpAndSettle(const Duration(seconds: 6));
        expect(visited, ['/login?return=%2Fprofile']);
      },
    );

    testWidgets('a guest goes to the phone page (that is a full signup)', (
      tester,
    ) async {
      await pumpHome(tester);
      await tester.tap(find.text('buy'));
      await tester.pumpAndSettle();

      expect(phoneResult, isFalse);
      expect(visited, ['/login?return=%2Fprofile']);
      expect(find.text(_title), findsNothing);
    });
  });
}
