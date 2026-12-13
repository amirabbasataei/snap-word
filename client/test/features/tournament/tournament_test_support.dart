import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';
import 'package:wordchain/features/tournament/data/mock_tournament_repository.dart';

import '../../helpers/z_test_app.dart';

/// The moment every tournament golden is taken: 3 h 24 m 15 s before the 21:00
/// (Iran) start, so the registration countdown reads ۰۳:۲۴:۱۵ like the canvas.
final tournamentGoldenNow = DateTime.utc(2026, 11, 20, 14, 5, 45);

/// The canvas schedule: the first round is at 21:00 Iran time (17:30 UTC).
final tournamentGoldenFirstRound = DateTime.utc(2026, 11, 20, 17, 30);

MockTournamentRepository goldenRepo({
  TournamentRegistrationStart start = TournamentRegistrationStart.open,
  int stage = 1,
  bool live = true,
  bool alive = true,
  DateTime? now,
}) => MockTournamentRepository(
  now: () => now ?? tournamentGoldenNow,
  latency: Duration.zero,
  firstRoundStart: tournamentGoldenFirstRound,
  start: start,
  bracketStage: stage,
  bracketLive: live,
  playerAlive: alive,
);

typedef TournamentRegistrationStart = MockRegistrationStart;

/// Pumps [view] on a 396×812 dp screen at 2× (the canvas' artboard, status
/// and gesture bars excluded) and compares it with `goldens/<name>.png`.
Future<void> expectTournamentGolden(
  WidgetTester tester,
  Widget view,
  String name, {
  Brightness brightness = Brightness.light,
}) async {
  await loadVazirmatn();
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(396 * 2, 812 * 2);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.light ? AppTheme.light : AppTheme.dark,
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
      home: view,
    ),
  );
  await tester.pump();
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

/// Used by the cubit tests: a repository that answers at once.
TournamentRepository instantRepo() => goldenRepo();
