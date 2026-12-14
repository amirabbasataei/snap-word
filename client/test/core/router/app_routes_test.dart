import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/app_router.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/widgets/z_bottom_nav.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/view/widgets/z_game_hud.dart';
import 'package:wordchain/features/leaderboard/view/z_board_screen.dart';

import '../../helpers/game_fakes.dart';
import '../../helpers/z_test_app.dart';

/// The app's own router: `/leaderboard` is a pushed page since «اتاق» took the
/// board's tab, and old pushes and admin campaigns still name it. A guest keeps
/// the screens free of server calls.
void main() {
  setUpAll(loadVazirmatn);

  setUp(() async {
    await GetIt.I.reset();
    GetIt.I.registerSingleton<AuthCubit>(FakeAuthCubit());
  });

  tearDown(() => GetIt.I.reset());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Widget app(String initialLocation) => MaterialApp.router(
    theme: AppTheme.light,
    routerConfig: buildAppRouter(initialLocation: initialLocation),
    builder:
        (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
  );

  void expectBoard() {
    expect(find.byType(ZBoardScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ZBoardScreen),
        matching: find.byType(ZGameBackButton),
      ),
      findsOneWidget,
    );
    expect(find.byType(ZBottomNav), findsNothing);
  }

  testWidgets('/leaderboard from a cold start is the pushed board', (
    tester,
  ) async {
    await tester.pumpWidget(app('/leaderboard'));
    await settle(tester);
    expectBoard();
  });

  testWidgets('a push naming /leaderboard opens it (go, as main.dart does)', (
    tester,
  ) async {
    await tester.pumpWidget(app('/debug/party'));
    await settle(tester);
    expect(find.byType(ZBoardScreen), findsNothing);

    final context = rootNavigatorKey.currentContext!;
    GoRouter.of(context).go('/leaderboard');
    await settle(tester);
    expectBoard();
  });
}
