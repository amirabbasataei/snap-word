import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/features/home/view/widgets/home_hero.dart';
import 'package:wordchain/features/home/view/widgets/home_league_button.dart';
import 'package:wordchain/features/home/view/widgets/home_view.dart';
import 'package:wordchain/features/league/cubit/home_league_cubit.dart';
import 'package:wordchain/features/league/data/home_league.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/data/league_repository.dart';
import 'package:wordchain/features/league/data/mock_league_repository.dart';

import '../../helpers/z_test_app.dart';

/// The Home league button (canvas 21p–21r). Goldens are 2× crops of the
/// button column on a flat sky colour, named after the artboard; they were
/// compared with a headless-Chrome render of the same markup (see
/// docs/league.md § Home module).
void main() {
  setUpAll(loadVazirmatn);

  final now = DateTime(2030, 1, 4, 17, 35, 42);
  // The canvas default `leagueIn`: 12258 s = ۰۳:۲۴:۱۸.
  final start = now.add(const Duration(seconds: 12258));

  HomeLeagueModule module(HomeLeagueMode mode) => HomeLeagueModule(
    mode: mode,
    countdownTo: mode == HomeLeagueMode.live ? null : start,
    round: mode == HomeLeagueMode.live ? 2 : null,
    route: HomeLeagueModule.registerRoute,
  );

  Future<void> shot(
    WidgetTester tester,
    String name,
    HomeLeagueMode mode,
    Brightness brightness,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(280, 340);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      zTestApp(
        Builder(
          builder:
              (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: ColoredBox(
                  color: context.zs.sky2,
                  child: Stack(
                    children: [
                      Positioned(
                        left: 12,
                        top: 20,
                        child: HomeLeagueButton(
                          module: module(mode),
                          now: () => now,
                          onTap: () {},
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ),
        brightness: brightness,
        reduceMotion: true,
      ),
    );
    await tester.pump();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/${name}_home_league.png'),
    );
  }

  testWidgets(
    '21pL soon',
    (t) => shot(t, '21pL', HomeLeagueMode.soon, Brightness.light),
  );
  testWidgets(
    '21qL registered',
    (t) => shot(t, '21qL', HomeLeagueMode.registered, Brightness.light),
  );
  testWidgets(
    '21rL live',
    (t) => shot(t, '21rL', HomeLeagueMode.live, Brightness.light),
  );
  testWidgets(
    '21pD soon dark',
    (t) => shot(t, '21pD', HomeLeagueMode.soon, Brightness.dark),
  );
  testWidgets(
    '21qD registered dark',
    (t) => shot(t, '21qD', HomeLeagueMode.registered, Brightness.dark),
  );
  testWidgets(
    '21rD live dark',
    (t) => shot(t, '21rD', HomeLeagueMode.live, Brightness.dark),
  );

  group('module from the registration', () {
    /// The mock's edition (first round at [start]) with the given standing.
    Future<LeagueRegistration> reg(
      LeagueRegistrationStatus status, {
      int? mySeat,
      LeagueRoundKind? live,
    }) async {
      final repo = MockLeagueRepository(
        latency: Duration.zero,
        now: () => now,
        firstRoundStart: start,
      );
      final base = (await repo.fetchRegistration())!;
      return LeagueRegistration(
        edition: base.edition,
        status: status,
        seats: base.seats,
        mySeat: mySeat,
        liveRound: live,
      );
    }

    test('open → soon, to the register page, counting to the start', () async {
      final m =
          HomeLeagueModule.from(await reg(LeagueRegistrationStatus.open), now)!;
      expect(m.mode, HomeLeagueMode.soon);
      expect(m.route, HomeLeagueModule.registerRoute);
      expect(m.countdownTo, start);
    });

    test('full and needs-verification also read as soon', () async {
      for (final s in [
        LeagueRegistrationStatus.full,
        LeagueRegistrationStatus.needsVerification,
      ]) {
        expect(
          HomeLeagueModule.from(await reg(s), now)!.mode,
          HomeLeagueMode.soon,
          reason: '$s',
        );
      }
    });

    test(
      'registered → check badge; after the draw it opens the bracket',
      () async {
        final r = await reg(LeagueRegistrationStatus.registered, mySeat: 3);
        expect(HomeLeagueModule.from(r, now)!.mode, HomeLeagueMode.registered);
        expect(
          HomeLeagueModule.from(r, now)!.route,
          HomeLeagueModule.registerRoute,
        );
        final late = start.subtract(const Duration(minutes: 4));
        expect(
          HomeLeagueModule.from(r, late)!.route,
          HomeLeagueModule.bracketRoute,
        );
      },
    );

    test('a live round → «زنده · دور N» to the bracket', () async {
      final r = await reg(
        LeagueRegistrationStatus.closed,
        mySeat: 3,
        live: LeagueRoundKind.quarterFinal,
      );
      final m =
          HomeLeagueModule.from(r, start.add(const Duration(minutes: 31)))!;
      expect(m.mode, HomeLeagueMode.live);
      expect(m.round, 2);
      expect(m.route, HomeLeagueModule.bracketRoute);
    });

    test('between rounds it counts down to the next one', () async {
      final r = await reg(LeagueRegistrationStatus.closed, mySeat: 3);
      final m =
          HomeLeagueModule.from(r, start.add(const Duration(minutes: 40)))!;
      expect(m.mode, HomeLeagueMode.registered);
      expect(m.countdownTo, start.add(const Duration(minutes: 60)));
    });

    test('a spectator between rounds still sees the countdown', () async {
      final r = await reg(LeagueRegistrationStatus.closed);
      final m =
          HomeLeagueModule.from(r, start.add(const Duration(minutes: 40)))!;
      expect(m.mode, HomeLeagueMode.soon);
    });

    test('a league that is over hides the button', () async {
      final r = await reg(LeagueRegistrationStatus.closed, mySeat: 3);
      expect(
        HomeLeagueModule.from(r, start.add(const Duration(hours: 3))),
        isNull,
      );
    });
  });

  group('HomeLeagueCubit', () {
    test(
      'no league → null; a league → its module; a failed reload keeps it',
      () async {
        final repo = MockLeagueRepository(
          latency: Duration.zero,
          now: () => now,
          firstRoundStart: start,
        );
        final cubit = HomeLeagueCubit(repo, now: () => now);
        addTearDown(cubit.close);
        expect(cubit.state, isNull);

        await cubit.load();
        expect(cubit.state?.mode, HomeLeagueMode.soon);

        repo.noLeague = true;
        await cubit.load();
        expect(cubit.state, isNull);

        repo.noLeague = false;
        await cubit.load();
        repo.failNext = const LeagueException(code: 'x', message: 'x');
        await cubit.load();
        expect(cubit.state?.mode, HomeLeagueMode.soon);
      },
    );
  });

  group('HomeHero', () {
    Future<void> hero(WidgetTester tester, HomeLeagueModule? league) async {
      var taps = <String>[];
      await tester.pumpWidget(
        zTestApp(
          Center(
            child: HomeHero(
              words: HomeView.heroWords,
              animate: false,
              chestReady: false,
              dailyDot: false,
              onDaily: () {},
              onChest: () {},
              league: league,
              onLeague: () => taps.add('league'),
              leagueNow: () => now,
            ),
          ),
          reduceMotion: true,
        ),
      );
      await tester.pump();
      // The button is always there; the AI lives behind «بازی» now.
      expect(find.text('حریف هوشمند'), findsNothing);
      expect(find.text('لیگ'), findsOneWidget);
      await tester.tap(find.text('لیگ'));
      expect(taps, ['league']);
    }

    testWidgets('without a league the button stays', (t) => hero(t, null));
    testWidgets(
      'with a league the button is the same',
      (t) => hero(t, module(HomeLeagueMode.soon)),
    );

    testWidgets('the pill counts down by the second', (tester) async {
      var clock = now;
      await tester.pumpWidget(
        zTestApp(
          HomeLeagueButton(
            module: module(HomeLeagueMode.soon),
            now: () => clock,
            onTap: () {},
          ),
          reduceMotion: true,
        ),
      );
      expect(find.text('۰۳:۲۴:۱۸'), findsOneWidget);
      clock = clock.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('۰۳:۲۴:۱۷'), findsOneWidget);
    });

    testWidgets('the live pill names the round', (tester) async {
      await tester.pumpWidget(
        zTestApp(
          HomeLeagueButton(
            module: module(HomeLeagueMode.live),
            now: () => now,
            onTap: () {},
          ),
          reduceMotion: true,
        ),
      );
      expect(find.text('زنده · دور ۲'), findsOneWidget);
    });
  });
}
