import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/widgets/z_bottom_nav.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/cubit/tournaments_cubit.dart';
import 'package:wordchain/features/tournament/data/mock_tournament_repository.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';
import 'package:wordchain/features/tournament/view/tournament_registration_screen.dart';
import 'package:wordchain/features/tournament/view/tournaments_screen.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_bracket_tree.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_registration_info.dart';

import '../../helpers/z_test_app.dart';
import 'tournament_test_support.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(360, 720),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
      home: child,
    ),
  );
  await tester.pump();
}

MockTournamentRepository _repo({
  int capacity = 16,
  int stage = 1,
  bool alive = true,
  TournamentRegistrationStatus start = TournamentRegistrationStatus.open,
}) => MockTournamentRepository(
  now: () => tournamentGoldenNow,
  latency: Duration.zero,
  firstRoundStart: tournamentGoldenFirstRound,
  capacity: capacity,
  bracketStage: stage,
  playerAlive: alive,
  start: start,
);

void main() {
  setUpAll(loadVazirmatn);

  group('TournamentsCubit (the tab and its dot)', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('a tournament not looked at yet raises the dot, once', () async {
      final repo = _repo();
      final cubit = TournamentsCubit(repo, prefs: prefs);
      addTearDown(cubit.close);

      await cubit.load();
      expect(cubit.state.load, TournamentLoad.loaded);
      expect(cubit.state.hasNew, isTrue);

      await cubit.markSeen();
      expect(cubit.state.hasNew, isFalse);
      await cubit.load();
      expect(cubit.state.hasNew, isFalse);

      // Remembered across launches.
      final again = TournamentsCubit(repo, prefs: prefs);
      addTearDown(again.close);
      await again.load();
      expect(again.state.hasNew, isFalse);
    });

    test('finished tournaments never raise it', () async {
      final repo = _repo()..noTournament = true;
      final listed = (await _repo().fetchOverview()).active.single;
      repo.completed = [listed];
      final cubit = TournamentsCubit(repo, prefs: prefs);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.load, TournamentLoad.loaded);
      expect(cubit.state.hasNew, isFalse);
    });

    test(
      'a failed reload keeps the list; a failed first load says so',
      () async {
        final repo = _repo();
        final cubit = TournamentsCubit(repo, prefs: prefs);
        addTearDown(cubit.close);

        repo.failNext = const TournamentException(code: 'x', message: 'نشد');
        await cubit.load();
        expect(cubit.state.load, TournamentLoad.failed);
        expect(cubit.state.message, 'نشد');

        await cubit.load();
        repo.failNext = const TournamentException(code: 'x', message: 'نشد');
        await cubit.load();
        expect(cubit.state.load, TournamentLoad.loaded);

        repo.noTournament = true;
        await cubit.load();
        expect(cubit.state.load, TournamentLoad.empty);
      },
    );
  });

  group('Tournament tab', () {
    Future<TournamentsState> state() async {
      final repo = _repo();
      final active = (await repo.fetchOverview()).active.single;
      return TournamentsState(
        load: TournamentLoad.loaded,
        overview: TournamentOverview(
          active: [active],
          completed: [
            TournamentSummary(
              edition: active.edition,
              status: TournamentRegistrationStatus.finished,
              seated: 16,
              drawn: true,
              champion: const TournamentPlayer(
                id: 'c',
                name: 'نوید',
                initial: 'ن',
                tint: TournamentTint.teal,
              ),
            ),
          ],
        ),
      );
    }

    testWidgets('a guest sees the prizes and is invited to register', (
      t,
    ) async {
      final log = <String>[];
      await _pump(
        t,
        TournamentsView(
          state: await state(),
          guest: true,
          onRetry: () {},
          onJoin: () => log.add('join'),
          onOpen: (id) => log.add('open'),
          onBracket: (id) => log.add('bracket'),
        ),
        size: const Size(360, 2000),
      );
      expect(
        find.text('قهرمان می‌بره: بستهٔ اینترنت ۳۰ گیگی + ۱٬۰۰۰ سکه'),
        findsOneWidget,
      );
      expect(find.text('تورنمنت‌های فعال'), findsOneWidget);
      expect(find.text('تموم‌شده‌ها'), findsOneWidget);
      expect(find.text('قهرمان: نوید'), findsOneWidget);
      expect(find.text('۵۰۰ سکه'), findsNWidgets(2));
      await t.tap(find.text('ثبت‌نام'));
      await t.tap(find.text('جزئیات').first);
      await t.tap(find.text('جدول نهایی'));
      expect(log, ['join', 'open', 'bracket']);
    });

    testWidgets('a signed-in player gets no invitation', (t) async {
      await _pump(
        t,
        TournamentsView(
          state: await state(),
          guest: false,
          onRetry: () {},
          onJoin: () {},
          onOpen: (_) {},
          onBracket: (_) {},
        ),
      );
      expect(find.text('ثبت‌نام کن و جایزه ببر'), findsNothing);
    });
  });

  group('details page at any size', () {
    for (final capacity in [4, 16, 64, 256]) {
      testWidgets('$capacity players', (t) async {
        final repo = _repo(
          capacity: capacity,
          start: TournamentRegistrationStatus.registered,
        );
        final r = await repo.fetchRegistration('x');
        await _pump(
          t,
          TournamentRegistrationView(
            state: TournamentRegistrationState(
              load: TournamentLoad.loaded,
              registration: r,
            ),
            now: () => tournamentGoldenNow,
            onBack: () {},
            onRetry: () {},
            actions: TournamentRegistrationActions(
              onRegister: () {},
              onCancel: () {},
              onWaitingList: () {},
              onOpenBracket: () {},
              onVerifyPhone: () {},
            ),
            onReminder: (_) {},
          ),
          size: const Size(360, 2600),
        );
        expect(t.takeException(), isNull);
        expect(find.textContaining('صندلی'), findsNothing);
        expect(
          find.byKey(const ValueKey('tournament-capacity-bar')),
          capacity > 32 ? findsOneWidget : findsNothing,
        );
      });
    }
  });

  group('big bracket', () {
    Future<void> open(
      WidgetTester tester,
      TournamentBracket b, {
      Size size = const Size(360, 640),
    }) async {
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: 500,
              child: TournamentBracketViewport(bracket: b),
            ),
          ),
        ),
        size: size,
      );
    }

    Rect viewer(WidgetTester t) =>
        t.getRect(find.byKey(const ValueKey('tournament-bracket-viewer')));
    Rect mine(WidgetTester t) =>
        t.getRect(find.byKey(const ValueKey('tournament-my-position')));

    testWidgets('opens on the player, far down a 256 draw', (t) async {
      // The mock's player is in slot 6; a spectator-sized offset is checked
      // with the champion below.
      final b = (await _repo(capacity: 256).fetchBracket('x'))!;
      await open(t, b);
      expect(t.takeException(), isNull);
      expect(viewer(t).contains(mine(t).center), isTrue);
    });

    testWidgets('a player low in the draw is scrolled to', (t) async {
      final base = (await _repo(capacity: 256, stage: 0).fetchBracket('x'))!;
      final low = TournamentBracket(
        editionId: base.editionId,
        players: base.players,
        rounds: base.rounds,
        myId: 'player-200',
      );
      await open(t, low);
      expect(viewer(t).contains(mine(t).center), isTrue);
      // Row 200 is about 5 400 dp down: well past the first screenful.
      expect((mine(t).center.dy - viewer(t).center.dy).abs(), lessThan(20));
    });

    testWidgets('pans both ways', (t) async {
      final b = (await _repo(capacity: 256, stage: 0).fetchBracket('x'))!;
      await open(t, b);
      final before = mine(t).center;
      await t.drag(
        find.byKey(const ValueKey('tournament-bracket-viewer')),
        const Offset(120, -90),
      );
      await t.pump();
      final after = mine(t).center;
      expect(after.dx, greaterThan(before.dx));
      expect(after.dy, lessThan(before.dy));
    });

    testWidgets('a knocked-out player is shown where they went out', (t) async {
      final b =
          (await _repo(
            capacity: 64,
            stage: 3,
            alive: false,
          ).fetchBracket('x'))!;
      expect(tournamentBracketFocus(b)!.column, b.myExitRound);
      await open(t, b);
      expect(viewer(t).contains(mine(t).center), isTrue);
    });

    test('the layout follows the number of players', () {
      for (final (n, rounds) in [(4, 2), (16, 4), (256, 8)]) {
        final l = TournamentBracketLayout(n);
        expect(l.rounds, rounds);
        expect(l.height, n * 27);
      }
      // The 16-player drawing is the canvas' 334 dp.
      expect(const TournamentBracketLayout(16).width, 334);
    });
  });

  group('bottom bar', () {
    testWidgets('five tabs; the new-tournament dot until it is open', (
      t,
    ) async {
      Widget nav(int current) => Scaffold(
        bottomNavigationBar: ZBottomNav(
          currentIndex: current,
          tournamentBadge: true,
          onTap: (_) {},
        ),
      );
      await _pump(t, nav(0));
      expect(t.takeException(), isNull);
      expect(find.text('تورنمنت'), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tournament-dot')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-update-dot')), findsNothing);
      expect(find.bySemanticsLabel('تورنمنت، تورنمنت جدید'), findsOneWidget);

      await _pump(t, nav(ZBottomNav.tournamentIndex));
      expect(find.byKey(const ValueKey('nav-tournament-dot')), findsNothing);
    });
  });
}
