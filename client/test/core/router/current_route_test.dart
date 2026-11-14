import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/current_route.dart';

void main() {
  testWidgets('a pushed /game counts as the current route', (tester) async {
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(path: '/home', builder: (_, __) => const Text('home')),
        GoRoute(path: '/game', builder: (_, __) => const Text('game')),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(currentRoutePath(router), '/home');
    expect(isInGameRoute(router), isFalse);

    router.push('/game');
    await tester.pumpAndSettle();
    // The bug: this still reads '/home' for an imperative push.
    expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
    expect(currentRoutePath(router), '/game');
    expect(isInGameRoute(router), isTrue);

    router.pop();
    await tester.pumpAndSettle();
    expect(isInGameRoute(router), isFalse);
  });
}
