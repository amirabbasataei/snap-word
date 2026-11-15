import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/services/challenge_watcher.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';

import '../../helpers/game_fakes.dart';

typedef _Joinable =
    ({
      String id,
      String roomId,
      String mode,
      String? opponent,
      String? challengedId,
    });

class _Repo extends FriendsRepository {
  _Repo() : super(dio: Dio());

  int fetches = 0;
  List<_Joinable> joinable = [];

  @override
  Future<List<_Joinable>> fetchJoinableChallenges() async {
    fetches++;
    return List.of(joinable);
  }
}

class _Socket extends Fake implements UserSocketService {
  final _events = StreamController<WebSocketEvent>.broadcast();
  final _connected = StreamController<void>.broadcast();

  @override
  Stream<WebSocketEvent> get events => _events.stream;
  @override
  Stream<void> get connected => _connected.stream;

  void accepted() =>
      _events.add(const WebSocketEvent('challenge_accepted', {}));
  void opened() => _connected.add(null);
}

_Joinable _challenge(String id) => (
  id: id,
  roomId: 'room-$id',
  mode: 'classic',
  opponent: 'friend-$id',
  challengedId: 'u-$id',
);

void main() {
  late _Repo repo;
  late _Socket socket;
  late GoRouter router;
  late ChallengeWatcher watcher;
  final pushed = <String>[];

  Future<void> boot(WidgetTester tester, {AuthState? auth}) async {
    repo = _Repo();
    socket = _Socket();
    pushed.clear();
    router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(path: '/home', builder: (_, _) => const Text('home')),
        GoRoute(
          path: '/game',
          builder: (_, state) {
            pushed.add((state.extra as dynamic).roomId as String);
            return const Text('game');
          },
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    watcher = ChallengeWatcher(
      repository: repo,
      auth: FakeAuthCubit(
        auth ?? const AuthAuthenticated(userId: 'me', username: 'me'),
      ),
      router: router,
      socket: socket,
    )..start();
  }

  testWidgets('joins when the server says a friend accepted', (tester) async {
    await boot(tester);
    repo.joinable = [_challenge('a')];

    socket.accepted();
    await tester.pumpAndSettle();

    expect(repo.fetches, 1);
    expect(pushed, ['room-a']);
    expect(isInGameRoute(router), isTrue);
    watcher.dispose();
  });

  testWidgets('sends no requests on its own: nothing polls', (tester) async {
    await boot(tester);
    await tester.pump(const Duration(minutes: 10));
    expect(repo.fetches, 0);
    watcher.dispose();
  });

  testWidgets('a (re)connect catches up on an accept made while offline', (
    tester,
  ) async {
    await boot(tester);
    repo.joinable = [_challenge('a')];

    socket.opened();
    await tester.pumpAndSettle();

    expect(pushed, ['room-a']);
    watcher.dispose();
  });

  testWidgets('a second accept never pulls the player out of a live game', (
    tester,
  ) async {
    await boot(tester);
    repo.joinable = [_challenge('a')];
    socket.accepted();
    await tester.pumpAndSettle();
    expect(pushed, ['room-a']);

    // The other friend accepts mid-match.
    repo.joinable = [_challenge('a'), _challenge('b')];
    socket.accepted();
    await tester.pumpAndSettle();
    expect(pushed, ['room-a'], reason: 'still in the first game');
    expect(isInGameRoute(router), isTrue);

    // Match over → the waiting room is joined, once.
    await tester.pump(const Duration(seconds: 4));
    router.pop();
    await tester.pumpAndSettle();
    expect(pushed, ['room-a', 'room-b']);
    watcher.dispose();
  });

  testWidgets('does nothing for a guest', (tester) async {
    await boot(tester, auth: const AuthGuest());
    repo.joinable = [_challenge('a')];
    socket.accepted();
    await tester.pumpAndSettle();
    expect(repo.fetches, 0);
    expect(pushed, isEmpty);
    watcher.dispose();
  });
}
