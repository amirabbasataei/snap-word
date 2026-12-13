import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/view/tournament_bracket_screen.dart';

import 'tournament_test_support.dart';

/// One golden per bracket artboard of the canvas (pages 21g–21k, light; 21g,
/// 21i and 21k also dark). Each name starts with the artboard's id.
void main() {
  Future<void> shot(
    WidgetTester tester,
    String name, {
    required int stage,
    required bool live,
    Brightness brightness = Brightness.light,
  }) async {
    // The canvas shows a different countdown per stage; pick the moment that
    // gives it for the fixed 21:00 · 21:30 · 22:00 · 22:30 schedule.
    final first = tournamentGoldenFirstRound;
    final now = switch ((stage, live)) {
      (0, _) => first.subtract(const Duration(minutes: 18, seconds: 40)),
      (1, true) => first.add(const Duration(minutes: 60 - 9, seconds: -20)),
      (1, false) => first.add(const Duration(minutes: 30 - 25, seconds: -10)),
      (2, _) => first.add(const Duration(minutes: 60 - 24, seconds: -35)),
      (3, _) => first.add(const Duration(minutes: 90 - 26, seconds: -5)),
      _ => first.add(const Duration(minutes: 100)),
    };
    final repo = goldenRepo(stage: stage, live: live, now: now);
    final b = await repo.fetchBracket('ed-1');
    await expectTournamentGolden(
      tester,
      TournamentBracketView(
        state: TournamentBracketState(load: TournamentLoad.loaded, bracket: b),
        now: () => now,
        onBack: () {},
        onRetry: () {},
        onStart: () {},
        onWatch: () {},
        onClaim: () {},
        onHome: () {},
      ),
      name,
      brightness: brightness,
    );
  }

  testWidgets('21gL bracket draw done', (t) async {
    await shot(t, '21gL_bracket_draw', stage: 0, live: false);
  });
  testWidgets('21hL bracket after round 1, round 2 live', (t) async {
    await shot(t, '21hL_bracket_round2_live', stage: 1, live: true);
  });
  testWidgets('21iL bracket after the quarter-finals', (t) async {
    await shot(t, '21iL_bracket_after_qf', stage: 2, live: false);
  });
  testWidgets('21jL bracket after the semi-finals', (t) async {
    await shot(t, '21jL_bracket_after_sf', stage: 3, live: false);
  });
  testWidgets('21kL bracket champion', (t) async {
    await shot(t, '21kL_bracket_champion', stage: 4, live: false);
  });
  testWidgets('21gD bracket draw done dark', (t) async {
    await shot(
      t,
      '21gD_bracket_draw',
      stage: 0,
      live: false,
      brightness: Brightness.dark,
    );
  });
  testWidgets('21iD bracket after the quarter-finals dark', (t) async {
    await shot(
      t,
      '21iD_bracket_after_qf',
      stage: 2,
      live: false,
      brightness: Brightness.dark,
    );
  });
  testWidgets('21kD bracket champion dark', (t) async {
    await shot(
      t,
      '21kD_bracket_champion',
      stage: 4,
      live: false,
      brightness: Brightness.dark,
    );
  });
}
