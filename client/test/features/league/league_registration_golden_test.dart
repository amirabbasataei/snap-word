import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/league/cubit/league_state.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/view/league_registration_screen.dart';
import 'package:wordchain/features/league/view/widgets/league_registration_info.dart';

import 'league_test_support.dart';

/// One golden per registration artboard of the canvas (pages 21a–21e, light;
/// 21a and 21b also dark). Each name starts with the artboard's id.
void main() {
  Future<void> shot(
    WidgetTester tester,
    String name,
    LeagueRegistrationStart start, {
    Brightness brightness = Brightness.light,
  }) async {
    final repo = goldenRepo(start: start);
    final r = await repo.fetchRegistration();
    await expectLeagueGolden(
      tester,
      LeagueRegistrationView(
        state: LeagueRegistrationState(
          load: LeagueLoad.loaded,
          registration: r,
        ),
        now: () => leagueGoldenNow,
        onBack: () {},
        onRetry: () {},
        onReminder: (_) {},
        actions: LeagueRegistrationActions(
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
    await shot(t, '21aL_registration_open', LeagueRegistrationStatus.open);
  });
  testWidgets('21bL registration registered', (t) async {
    await shot(
      t,
      '21bL_registration_registered',
      LeagueRegistrationStatus.registered,
    );
  });
  testWidgets('21cL registration full', (t) async {
    await shot(t, '21cL_registration_full', LeagueRegistrationStatus.full);
  });
  testWidgets('21dL registration closed', (t) async {
    await shot(t, '21dL_registration_closed', LeagueRegistrationStatus.closed);
  });
  testWidgets('21eL registration needs verification', (t) async {
    await shot(
      t,
      '21eL_registration_verify',
      LeagueRegistrationStatus.needsVerification,
    );
  });
  testWidgets('21aD registration open dark', (t) async {
    await shot(
      t,
      '21aD_registration_open',
      LeagueRegistrationStatus.open,
      brightness: Brightness.dark,
    );
  });
  testWidgets('21bD registration registered dark', (t) async {
    await shot(
      t,
      '21bD_registration_registered',
      LeagueRegistrationStatus.registered,
      brightness: Brightness.dark,
    );
  });
}
