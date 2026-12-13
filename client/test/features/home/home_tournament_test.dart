import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/features/home/view/widgets/home_hero.dart';
import 'package:wordchain/features/home/view/widgets/home_tournament_button.dart';
import 'package:wordchain/features/home/view/widgets/home_view.dart';
import 'package:wordchain/features/tournament/data/home_tournament.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_routes.dart';
import 'package:wordchain/features/tournament/data/mock_tournament_repository.dart';

import '../../helpers/z_test_app.dart';

/// The Home tournament button (canvas 21p–21r). Goldens are 2× crops of the
/// button column on a flat sky colour, named after the artboard; they were
/// compared with a headless-Chrome render of the same markup (see
/// docs/tournament.md § Home module).
void main() {
  setUpAll(loadVazirmatn);

  final now = DateTime(2030, 1, 4, 17, 35, 42);
  // The canvas default `tournamentIn`: 12258 s = ۰۳:۲۴:۱۸.
  final start = now.add(const Duration(seconds: 12258));

  HomeTournamentModule module(HomeTournamentMode mode) => HomeTournamentModule(
    mode: mode,
    countdownTo: mode == HomeTournamentMode.live ? null : start,
    round: mode == HomeTournamentMode.live ? 2 : null,
    route: TournamentRoutes.detail('tournament-friday-night'),
  );

  Future<void> shot(
    WidgetTester tester,
    String name,
    HomeTournamentMode mode,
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
                        child: HomeTournamentButton(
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
      matchesGoldenFile('goldens/${name}_home_tournament.png'),
    );
  }

  testWidgets(
    '21pL soon',
    (t) => shot(t, '21pL', HomeTournamentMode.soon, Brightness.light),
  );
  testWidgets(
    '21qL registered',
    (t) => shot(t, '21qL', HomeTournamentMode.registered, Brightness.light),
  );
  testWidgets(
    '21rL live',
    (t) => shot(t, '21rL', HomeTournamentMode.live, Brightness.light),
  );
  testWidgets(
    '21pD soon dark',
    (t) => shot(t, '21pD', HomeTournamentMode.soon, Brightness.dark),
  );
  testWidgets(
    '21qD registered dark',
    (t) => shot(t, '21qD', HomeTournamentMode.registered, Brightness.dark),
  );
  testWidgets(
    '21rD live dark',
    (t) => shot(t, '21rD', HomeTournamentMode.live, Brightness.dark),
  );

  group('module from the tournament list', () {
    /// The mock's edition (first round at [start]) with the given standing.
    Future<TournamentSummary> reg(
      TournamentRegistrationStatus status, {
      int? mySeat,
      int? live,
    }) async {
      final repo = MockTournamentRepository(
        latency: Duration.zero,
        now: () => now,
        firstRoundStart: start,
      );
      final base = (await repo.fetchOverview()).active.single;
      return TournamentSummary(
        edition: base.edition,
        status: status,
        seated: base.seated,
        mySeat: mySeat,
        liveRound: live,
      );
    }

    test('open → soon, to the register page, counting to the start', () async {
      final m =
          HomeTournamentModule.from(
            await reg(TournamentRegistrationStatus.open),
            now,
          )!;
      expect(m.mode, HomeTournamentMode.soon);
      expect(m.route, TournamentRoutes.detail('tournament-friday-night'));
      expect(m.countdownTo, start);
    });

    test('full and needs-verification also read as soon', () async {
      for (final s in [
        TournamentRegistrationStatus.full,
        TournamentRegistrationStatus.needsVerification,
      ]) {
        expect(
          HomeTournamentModule.from(await reg(s), now)!.mode,
          HomeTournamentMode.soon,
          reason: '$s',
        );
      }
    });

    test(
      'registered → check badge; after the draw it opens the bracket',
      () async {
        final r = await reg(TournamentRegistrationStatus.registered, mySeat: 3);
        expect(
          HomeTournamentModule.from(r, now)!.mode,
          HomeTournamentMode.registered,
        );
        expect(
          HomeTournamentModule.from(r, now)!.route,
          TournamentRoutes.detail('tournament-friday-night'),
        );
        final late = start.subtract(const Duration(minutes: 4));
        expect(
          HomeTournamentModule.from(r, late)!.route,
          TournamentRoutes.bracket('tournament-friday-night'),
        );
      },
    );

    test('a live round → «زنده · دور N» to the bracket', () async {
      final r = await reg(
        TournamentRegistrationStatus.closed,
        mySeat: 3,
        live: 8,
      );
      final m =
          HomeTournamentModule.from(r, start.add(const Duration(minutes: 31)))!;
      expect(m.mode, HomeTournamentMode.live);
      expect(m.round, 2);
      expect(m.route, TournamentRoutes.bracket('tournament-friday-night'));
    });

    test('between rounds it counts down to the next one', () async {
      final r = await reg(TournamentRegistrationStatus.closed, mySeat: 3);
      final m =
          HomeTournamentModule.from(r, start.add(const Duration(minutes: 40)))!;
      expect(m.mode, HomeTournamentMode.registered);
      expect(m.countdownTo, start.add(const Duration(minutes: 60)));
    });

    test('a spectator between rounds still sees the countdown', () async {
      final r = await reg(TournamentRegistrationStatus.closed);
      final m =
          HomeTournamentModule.from(r, start.add(const Duration(minutes: 40)))!;
      expect(m.mode, HomeTournamentMode.soon);
    });

    test('a tournament that is over hides the button', () async {
      final r = await reg(TournamentRegistrationStatus.closed, mySeat: 3);
      expect(
        HomeTournamentModule.from(r, start.add(const Duration(hours: 3))),
        isNull,
      );
    });
  });

  group('which tournament the button follows', () {
    test('the one the player is in wins over an earlier one', () async {
      final repo = MockTournamentRepository(
        latency: Duration.zero,
        now: () => now,
        firstRoundStart: start,
      );
      final base = (await repo.fetchOverview()).active.single;
      final mine = TournamentSummary(
        edition: base.edition,
        status: TournamentRegistrationStatus.registered,
        mySeat: 2,
      );
      expect(HomeTournamentModule.pick(const [], now), isNull);
      expect(
        HomeTournamentModule.pick([base, mine], now)!.mode,
        HomeTournamentMode.registered,
      );
      expect(
        HomeTournamentModule.pick([base], now)!.mode,
        HomeTournamentMode.soon,
      );
    });
  });
  group('HomeHero', () {
    Future<void> hero(
      WidgetTester tester,
      HomeTournamentModule? tournament,
    ) async {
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
              tournament: tournament,
              onTournament: () => taps.add('tournament'),
              tournamentNow: () => now,
            ),
          ),
          reduceMotion: true,
        ),
      );
      await tester.pump();
      // The button is always there; the AI lives behind «بازی» now.
      expect(find.text('حریف هوشمند'), findsNothing);
      expect(find.text('تورنمنت'), findsOneWidget);
      await tester.tap(find.text('تورنمنت'));
      expect(taps, ['tournament']);
    }

    testWidgets('without a tournament the button stays', (t) => hero(t, null));
    testWidgets(
      'with a tournament the button is the same',
      (t) => hero(t, module(HomeTournamentMode.soon)),
    );

    testWidgets('the pill counts down by the second', (tester) async {
      var clock = now;
      await tester.pumpWidget(
        zTestApp(
          HomeTournamentButton(
            module: module(HomeTournamentMode.soon),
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
          HomeTournamentButton(
            module: module(HomeTournamentMode.live),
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
