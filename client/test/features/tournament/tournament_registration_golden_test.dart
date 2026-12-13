import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/tournament_registration_screen.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_registration_info.dart';

import 'tournament_test_support.dart';

/// One golden per registration artboard of the canvas (pages 21a–21e, light;
/// 21a and 21b also dark). Each name starts with the artboard's id.
void main() {
  Future<void> shot(
    WidgetTester tester,
    String name,
    TournamentRegistrationStart start, {
    Brightness brightness = Brightness.light,
  }) async {
    final repo = goldenRepo(start: start);
    final r = await repo.fetchRegistration('ed-1');
    await expectTournamentGolden(
      tester,
      TournamentRegistrationView(
        state: TournamentRegistrationState(
          load: TournamentLoad.loaded,
          registration: r,
        ),
        now: () => tournamentGoldenNow,
        onBack: () {},
        onRetry: () {},
        onReminder: (_) {},
        actions: TournamentRegistrationActions(
          onRegister: () {},
          onCancel: () {},
          onWaitingList: () {},
          onOpenBracket: () {},
          onVerifyPhone: () {},
        ),
      ),
      name,
      brightness: brightness,
    );
  }

  testWidgets('21aL registration open', (t) async {
    await shot(t, '21aL_registration_open', TournamentRegistrationStatus.open);
  });
  testWidgets('21bL registration registered', (t) async {
    await shot(
      t,
      '21bL_registration_registered',
      TournamentRegistrationStatus.registered,
    );
  });
  testWidgets('21cL registration full', (t) async {
    await shot(t, '21cL_registration_full', TournamentRegistrationStatus.full);
  });
  testWidgets('21dL registration closed', (t) async {
    await shot(
      t,
      '21dL_registration_closed',
      TournamentRegistrationStatus.closed,
    );
  });
  testWidgets('21eL registration needs verification', (t) async {
    await shot(
      t,
      '21eL_registration_verify',
      TournamentRegistrationStatus.needsVerification,
    );
  });
  testWidgets('21aD registration open dark', (t) async {
    await shot(
      t,
      '21aD_registration_open',
      TournamentRegistrationStatus.open,
      brightness: Brightness.dark,
    );
  });
  testWidgets('21bD registration registered dark', (t) async {
    await shot(
      t,
      '21bD_registration_registered',
      TournamentRegistrationStatus.registered,
      brightness: Brightness.dark,
    );
  });
}
