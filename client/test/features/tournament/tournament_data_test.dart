import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/tournament/cubit/tournament_bracket_cubit.dart';
import 'package:wordchain/features/tournament/cubit/tournament_registration_cubit.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';

import 'tournament_test_support.dart';

void main() {
  group('TournamentBracket (derived)', () {
    Future<TournamentBracket> bracket({
      int stage = 1,
      bool live = true,
      bool alive = true,
    }) async =>
        (await goldenRepo(
          stage: stage,
          live: live,
          alive: alive,
        ).fetchBracket('ed-1'))!;

    test(
      'stage counts the decided rounds and live follows the round',
      () async {
        for (var s = 0; s <= 4; s++) {
          final b = await bracket(stage: s, live: false);
          expect(b.stage, s);
          expect(b.live, isFalse);
          expect(b.finished, s == 4);
        }
        final b = await bracket(stage: 1, live: true);
        expect(b.live, isTrue);
        expect(b.currentRound!.size, 8);
        expect(b.currentRound!.status, TournamentRoundStatus.live);
        // A finished night is never live, even if asked to be.
        expect((await bracket(stage: 4, live: true)).live, isFalse);
      },
    );

    test(
      'columns hold 16 · 8 · 4 · 2 · 1 slots, undecided ones are null',
      () async {
        final b = await bracket(stage: 2, live: false);
        expect(
          [for (var k = 0; k <= 4; k++) b.column(k).length],
          [16, 8, 4, 2, 1],
        );
        expect(b.column(0).every((id) => id != null), isTrue);
        expect(b.column(2).every((id) => id != null), isTrue);
        expect(b.column(3).every((id) => id == null), isTrue);
        expect(b.column(4), [null]);
      },
    );

    test('the player goes through every round when alive', () async {
      final b = await bracket(stage: 4, live: false);
      for (var k = 0; k <= 4; k++) {
        expect(b.myIndexIn(k), greaterThanOrEqualTo(0), reason: 'column $k');
      }
      expect(b.championId, b.myId);
      expect(b.myExitRound, isNull);
    });

    test('a player knocked out in the quarter-final knows where', () async {
      final b = await bracket(stage: 2, live: false, alive: false);
      expect(b.myExitRound, 1);
      expect(b.myIndexIn(2), -1);
      expect(
        (await bracket(stage: 4, live: false, alive: false)).championId,
        isNot(b.myId),
      );
    });

    test('scores always favour the winner', () async {
      final b = await bracket(stage: 4, live: false);
      for (var k = 0; k < 4; k++) {
        final col = b.column(k);
        for (var j = 0; j < b.rounds[k].matches.length; j++) {
          final m = b.rounds[k].matches[j];
          final aWon = m.winnerId == col[2 * j];
          expect(aWon ? m.scoreA! > m.scoreB! : m.scoreB! > m.scoreA!, isTrue);
        }
      }
    });
  });

  group('MockTournamentRepository registration', () {
    test('open → register takes seat 12, cancel frees it', () async {
      final repo = goldenRepo();
      var r = (await repo.fetchRegistration('ed-1'))!;
      expect(r.status, TournamentRegistrationStatus.open);
      expect([r.filled, r.free], [11, 5]);

      r = await repo.register('ed-1');
      expect(r.status, TournamentRegistrationStatus.registered);
      expect(r.mySeat, 12);
      expect(r.filled, 12);

      r = await repo.cancelRegistration('ed-1');
      expect(r.status, TournamentRegistrationStatus.open);
      expect(r.mySeat, isNull);
      expect(r.filled, 11);
    });

    test('full: no seat, the waiting list grows', () async {
      final repo = goldenRepo(start: TournamentRegistrationStatus.full);
      await expectLater(
        repo.register('ed-1'),
        throwsA(
          isA<TournamentException>().having(
            (e) => e.code,
            'code',
            'tournament_full',
          ),
        ),
      );
      final r = await repo.joinWaitingList('ed-1');
      expect(r.waitingCount, 8);
    });

    test('closed and unverified players cannot register', () async {
      await expectLater(
        goldenRepo(start: TournamentRegistrationStatus.closed).register('ed-1'),
        throwsA(
          isA<TournamentException>().having(
            (e) => e.code,
            'code',
            'tournament_closed',
          ),
        ),
      );
      await expectLater(
        goldenRepo(
          start: TournamentRegistrationStatus.needsVerification,
        ).register('ed-1'),
        throwsA(
          isA<TournamentException>().having(
            (e) => e.code,
            'code',
            'phone_not_verified',
          ),
        ),
      );
    });

    test('the reminder needs a seat', () async {
      final repo = goldenRepo();
      await expectLater(
        repo.setReminder('ed-1', true),
        throwsA(isA<TournamentException>()),
      );
      await repo.register('ed-1');
      expect((await repo.setReminder('ed-1', true)).reminderOn, isTrue);
      expect((await repo.setReminder('ed-1', false)).reminderOn, isFalse);
    });

    test('only the champion can claim, once', () async {
      await expectLater(
        goldenRepo(stage: 2, live: false).claimPrize('ed-1'),
        throwsA(isA<TournamentException>()),
      );
      final repo = goldenRepo(stage: 4, live: false);
      expect((await repo.claimPrize('ed-1')).prizeClaimed, isTrue);
      expect((await repo.fetchBracket('ed-1'))!.prizeClaimed, isTrue);
    });

    test('failNext fails one call, noTournament serves nothing', () async {
      final repo =
          goldenRepo()
            ..failNext = const TournamentException(
              code: 'x',
              message: 'خراب شد',
            );
      await expectLater(
        repo.fetchRegistration('ed-1'),
        throwsA(isA<TournamentException>()),
      );
      expect(await repo.fetchRegistration('ed-1'), isNotNull);
      repo.noTournament = true;
      expect(await repo.fetchRegistration('ed-1'), isNull);
      expect(await repo.fetchBracket('ed-1'), isNull);
    });

    test('the schedule is relative to the clock', () async {
      final r = (await goldenRepo().fetchRegistration('ed-1'))!;
      expect(
        r.edition.startsAt.difference(tournamentGoldenNow),
        const Duration(hours: 3, minutes: 24, seconds: 15),
      );
      expect(r.edition.rounds.map((e) => e.matchCount), [8, 4, 2, 1]);
      expect(
        r.edition.rounds[1].startsAt.difference(r.edition.rounds[0].startsAt),
        const Duration(minutes: 30),
      );
    });
  });

  group('cubits', () {
    test(
      'registration: load → empty / failed / loaded, silent keeps data',
      () async {
        final repo = goldenRepo();
        final cubit = TournamentRegistrationCubit(repo, 'ed-1');
        expect(cubit.state.load, TournamentLoad.loading);

        await cubit.load();
        expect(cubit.state.load, TournamentLoad.loaded);

        repo.failNext = const TournamentException(code: 'x', message: 'نشد');
        await cubit.load(silent: true);
        expect(
          cubit.state.load,
          TournamentLoad.loaded,
          reason: 'silent keeps data',
        );

        repo.failNext = const TournamentException(code: 'x', message: 'نشد');
        await cubit.load();
        expect(cubit.state.load, TournamentLoad.failed);
        expect(cubit.state.message, 'نشد');

        repo.noTournament = true;
        await cubit.load();
        expect(cubit.state.load, TournamentLoad.empty);
        await cubit.close();
      },
    );

    test(
      'registration: actions update the state and report failures',
      () async {
        final repo = goldenRepo();
        final cubit = TournamentRegistrationCubit(repo, 'ed-1');
        await cubit.load();

        expect(await cubit.register(), isA<TournamentActionOk>());
        expect(
          cubit.state.registration!.status,
          TournamentRegistrationStatus.registered,
        );
        expect(cubit.state.busy, isFalse);

        repo.failNext = const TournamentException(code: 'x', message: 'نشد');
        final r = await cubit.cancel();
        expect(r, isA<TournamentActionFailed>());
        expect((r as TournamentActionFailed).message, 'نشد');
        expect(
          cubit.state.registration!.status,
          TournamentRegistrationStatus.registered,
        );
        await cubit.close();
      },
    );

    test('bracket: reloads by itself when the next round is due', () {
      fakeAsync((async) {
        final repo = goldenRepo(stage: 1, live: false);
        final cubit = TournamentBracketCubit(
          repo,
          'ed-1',
          now: () => tournamentGoldenNow,
        );
        cubit.load();
        async.flushMicrotasks();
        final round = cubit.state.bracket!.currentRound!;
        expect(round.status, TournamentRoundStatus.upcoming);

        // The server opens the round; the page never gets the socket event.
        repo.bracketLive = true;
        repo.reset();
        async.elapse(round.startsAt.difference(tournamentGoldenNow));
        async.elapse(const Duration(seconds: 2));
        async.flushMicrotasks();
        expect(
          cubit.state.bracket!.currentRound!.status,
          TournamentRoundStatus.live,
        );
        cubit.close();
      });
    });

    test('bracket: load, claim and the unavailable match', () async {
      final repo = goldenRepo(stage: 4, live: false);
      final cubit = TournamentBracketCubit(repo, 'ed-1');
      await cubit.load();
      expect(cubit.state.load, TournamentLoad.loaded);

      expect(await cubit.joinMyMatch(), isA<TournamentActionFailed>());
      expect(await cubit.claimPrize(), isA<TournamentActionOk>());
      expect(cubit.state.bracket!.prizeClaimed, isTrue);
      await cubit.close();
    });
  });
}
