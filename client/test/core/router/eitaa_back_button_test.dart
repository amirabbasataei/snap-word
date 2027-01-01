import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/router/eitaa_back_button.dart';
import 'package:wordchain/core/services/eitaa/eitaa_web_app.dart';

class _Eitaa extends Fake implements EitaaWebApp {
  VoidCallback? onBack;
  bool? visible;

  @override
  void start({required VoidCallback onBack}) => this.onBack = onBack;

  @override
  void setBackButton({required bool visible}) => this.visible = visible;
}

void main() {
  late _Eitaa eitaa;
  late GoRouter router;
  var exitAsked = 0;

  Widget page(String name) => Scaffold(body: Text('page:$name'));

  /// The app's shape: a splash, tabs in a shell, and pages pushed over them.
  Future<void> open(WidgetTester tester) async {
    eitaa = _Eitaa();
    exitAsked = 0;
    final back = EitaaBackButton(eitaa);
    router = GoRouter(
      observers: [back],
      initialLocation: '/splash',
      routes: [
        GoRoute(path: '/splash', builder: (_, _) => page('splash')),
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => shell,
          branches: [
            for (final tab in ['home', 'friends'])
              StatefulShellBranch(
                routes: [GoRoute(path: '/$tab', builder: (_, _) => page(tab))],
              ),
          ],
        ),
        GoRoute(path: '/lobby', builder: (_, _) => page('lobby')),
        GoRoute(
          path: '/game',
          builder:
              (_, _) => PopScope(
                canPop: false,
                onPopInvokedWithResult: (_, _) => exitAsked++,
                child: page('game'),
              ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    back.attach(router);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester) async {
    eitaa.onBack!();
    await tester.pumpAndSettle();
  }

  String path() => currentRoutePath(router);

  testWidgets('hidden on the splash and on Home', (tester) async {
    await open(tester);
    expect(eitaa.visible, isFalse);
    router.go('/home');
    await tester.pumpAndSettle();
    expect(eitaa.visible, isFalse);
  });

  testWidgets('a tab goes Home', (tester) async {
    await open(tester);
    router.go('/friends');
    await tester.pumpAndSettle();
    expect(eitaa.visible, isTrue);
    await press(tester);
    expect(path(), '/home');
    expect(eitaa.visible, isFalse);
  });

  testWidgets('a pushed page closes, back to where it was opened', (
    tester,
  ) async {
    await open(tester);
    router.go('/friends');
    await tester.pumpAndSettle();
    router.push('/lobby');
    await tester.pumpAndSettle();
    expect(eitaa.visible, isTrue);
    await press(tester);
    expect(path(), '/friends');
  });

  testWidgets('a page with nothing under it goes Home', (tester) async {
    await open(tester);
    router.go('/lobby');
    await tester.pumpAndSettle();
    await press(tester);
    expect(path(), '/home');
  });

  testWidgets('a dialog over Home shows it, and is what closes', (
    tester,
  ) async {
    await open(tester);
    router.go('/home');
    await tester.pumpAndSettle();
    showDialog<void>(
      context: tester.element(find.text('page:home')),
      builder: (_) => const Text('dialog'),
    );
    await tester.pumpAndSettle();
    expect(eitaa.visible, isTrue);
    await press(tester);
    expect(find.text('dialog'), findsNothing);
    expect(path(), '/home');
    expect(eitaa.visible, isFalse);
  });

  testWidgets('a running game asks before it is left', (tester) async {
    await open(tester);
    router.go('/home');
    await tester.pumpAndSettle();
    router.push('/game');
    await tester.pumpAndSettle();
    await press(tester);
    expect(exitAsked, 1);
    expect(path(), '/game');
  });
}
