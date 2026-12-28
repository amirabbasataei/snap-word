import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/widgets/z_bottom_nav.dart';
import 'package:wordchain/features/app_update/app_update_prompter.dart';
import 'package:wordchain/features/app_update/cubit/app_update_cubit.dart';
import 'package:wordchain/features/app_update/data/app_store_launcher.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/app_update/data/app_version_repository.dart';
import 'package:wordchain/features/profile/view/widgets/profile_update_card.dart';

import '../../helpers/z_test_app.dart';

class _Repo extends Fake implements AppVersionRepository {
  VersionCheck answer = VersionCheck.upToDate;

  @override
  Future<VersionCheck> check(int build) async => answer;
}

const _latest = ReleaseNotes(
  buildNumber: 10,
  versionName: '1.0.5',
  changelog: 'چالش روزانه سه‌حالته شد\nباگ کیبورد درست شد',
  storeUrl: 'https://example.com/zanjir',
);
const _current = ReleaseNotes(
  buildNumber: 8,
  versionName: '1.0.3',
  changelog: 'دوستان رو با نقطهٔ سبز می‌بینی',
);

void main() {
  group('ZBottomNav profile dot', () {
    Future<void> pump(
      WidgetTester tester, {
      required bool badge,
      int index = 0,
    }) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        zTestApp(
          Scaffold(
            bottomNavigationBar: ZBottomNav(
              currentIndex: index,
              profileBadge: badge,
              onTap: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows on the profile tab when an update exists', (
      tester,
    ) async {
      await pump(tester, badge: true);
      expect(find.byKey(const ValueKey('nav-update-dot')), findsOneWidget);
      expect(find.bySemanticsLabel('من، آپدیت جدید'), findsOneWidget);
    });

    testWidgets('absent without an update, and hidden on the selected tab', (
      tester,
    ) async {
      await pump(tester, badge: false);
      expect(find.byKey(const ValueKey('nav-update-dot')), findsNothing);
      await pump(tester, badge: true, index: ZBottomNav.profileIndex);
      expect(find.byKey(const ValueKey('nav-update-dot')), findsNothing);
    });
  });

  testWidgets('ProfileUpdateCard shows the version, the notes and updates', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      zTestApp(
        Scaffold(
          body: ProfileUpdateCard(latest: _latest, onUpdate: () => taps++),
        ),
      ),
    );
    expect(find.text('نسخهٔ ۱.۰.۵ آماده‌ست'), findsOneWidget);
    expect(find.text('چالش روزانه سه‌حالته شد'), findsOneWidget);
    await tester.tap(find.text('آپدیت'));
    expect(taps, 1);
  });

  group('AppUpdatePrompter', () {
    late GoRouter router;
    late _Repo repo;
    late AppUpdateCubit cubit;
    late List<Uri> opened;
    final navKey = GlobalKey<NavigatorState>();

    Future<AppUpdatePrompter> boot(
      WidgetTester tester, {
      Map<String, Object> prefs = const {},
      int build = 8,
    }) async {
      SharedPreferences.setMockInitialValues(prefs);
      opened = [];
      router = GoRouter(
        navigatorKey: navKey,
        initialLocation: '/splash',
        routes: [
          for (final p in ['/splash', '/home', '/game', '/party-game'])
            GoRoute(
              path: p,
              builder: (_, _) => Scaffold(body: Text('page $p')),
            ),
        ],
      );
      cubit = AppUpdateCubit(
        repo: repo,
        prefs: await SharedPreferences.getInstance(),
      );
      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.light,
          routerConfig: router,
          builder:
              (context, child) => MediaQuery(
                // The mascot loops forever; reduced motion lets things settle.
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: child!,
                ),
              ),
        ),
      );
      final prompter = AppUpdatePrompter(
        cubit: cubit,
        router: router,
        launcher: AppStoreLauncher(
          opener: (u) async {
            opened.add(u);
            return true;
          },
        ),
        build: () async => build,
        context: () => navKey.currentState?.overlay?.context,
      )..start();
      addTearDown(prompter.dispose);
      await tester.pump();
      await tester.pump();
      return prompter;
    }

    setUp(() => repo = _Repo());

    testWidgets(
      'mandatory: held back on the splash and in a game, then blocks',
      (tester) async {
        repo.answer = const VersionCheck(
          updateAvailable: true,
          mandatory: true,
          latest: _latest,
        );
        await boot(tester);
        expect(find.text('باید آپدیت کنی!'), findsNothing); // still on /splash

        router.go('/home');
        await tester.pump();
        router.push('/game');
        await tester.pumpAndSettle();
        expect(find.text('باید آپدیت کنی!'), findsNothing); // never over a game

        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('باید آپدیت کنی!'), findsOneWidget);
        expect(find.text('باگ کیبورد درست شد'), findsOneWidget);
        expect(find.text('نسخهٔ ۱.۰.۵'), findsOneWidget);
      },
    );

    testWidgets('mandatory: held back over a group room game too', (
      tester,
    ) async {
      repo.answer = const VersionCheck(
        updateAvailable: true,
        mandatory: true,
        latest: _latest,
      );
      await boot(tester);
      router.go('/home');
      await tester.pump();
      router.push('/party-game');
      await tester.pumpAndSettle();
      expect(find.text('باید آپدیت کنی!'), findsNothing);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('باید آپدیت کنی!'), findsOneWidget);
    });

    testWidgets(
      'mandatory dialog cannot be dismissed; its button opens the store',
      (tester) async {
        repo.answer = const VersionCheck(
          updateAvailable: true,
          mandatory: true,
          latest: _latest,
        );
        await boot(tester);
        router.go('/home');
        await tester.pumpAndSettle();
        expect(find.text('باید آپدیت کنی!'), findsOneWidget);

        await tester.tapAt(const Offset(4, 4)); // the scrim
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute(); // the back button
        await tester.pumpAndSettle();
        expect(find.text('باید آپدیت کنی!'), findsOneWidget);

        await tester.tap(find.text('آپدیت'));
        await tester.pumpAndSettle();
        expect(opened.single.toString(), 'https://example.com/zanjir');
        expect(find.text('باید آپدیت کنی!'), findsOneWidget); // still blocking
      },
    );

    testWidgets('an optional update shows no dialog, only state', (
      tester,
    ) async {
      repo.answer = const VersionCheck(updateAvailable: true, latest: _latest);
      await boot(tester);
      router.go('/home');
      await tester.pumpAndSettle();
      expect(find.text('باید آپدیت کنی!'), findsNothing);
      expect(cubit.state.updateAvailable, isTrue);
    });

    testWidgets('after an update the notes show once and are remembered', (
      tester,
    ) async {
      repo.answer = const VersionCheck(current: _current);
      await boot(tester, prefs: {AppUpdateCubit.seenBuildKey: 7});
      router.go('/home');
      await tester.pumpAndSettle();
      expect(find.text('آپدیت شد!'), findsOneWidget);
      expect(find.text('دوستان رو با نقطهٔ سبز می‌بینی'), findsOneWidget);

      await tester.tap(find.text('باشه'));
      await tester.pumpAndSettle();
      expect(find.text('آپدیت شد!'), findsNothing);
      expect(cubit.state.whatsNew, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(AppUpdateCubit.seenBuildKey), 8);
    });

    testWidgets('a fresh install sees no dialog at all', (tester) async {
      repo.answer = const VersionCheck(current: _current);
      await boot(tester);
      router.go('/home');
      await tester.pumpAndSettle();
      expect(find.text('آپدیت شد!'), findsNothing);
    });
  });
}
