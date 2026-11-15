import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/game/view/game_screen.dart';

/// Sends the challenger into the private room as soon as the challenged friend
/// accepts, from whatever screen they are on.
///
/// The server tells the app over the user socket (`challenge_accepted`); no
/// timer runs. `GET /challenges/joinable` stays the source of truth and is read
/// only when something might have changed: that event, the socket (re)opening
/// (an accept can happen while the app is offline), and leaving a game (an
/// accept that arrived mid-match is held until then, never joined over it).
class ChallengeWatcher {
  ChallengeWatcher({
    required FriendsRepository repository,
    required AuthCubit auth,
    required GoRouter router,
    required UserSocketService socket,
  }) : _repo = repository,
       _auth = auth,
       _router = router,
       _socket = socket;

  final FriendsRepository _repo;
  final AuthCubit _auth;
  final GoRouter _router;
  final UserSocketService _socket;
  final Logger _log = Logger();

  final List<StreamSubscription<dynamic>> _subs = [];
  final Set<String> _handled = {};
  bool _checking = false;
  bool _again = false;
  bool _wasInGame = false;
  // True from pushing a room until it shows up on the route stack.
  bool _joining = false;
  Timer? _joiningGuard;

  void start() {
    _subs
      ..add(
        _socket.events
            .where((e) => e.type == 'challenge_accepted')
            .listen((_) => unawaited(check())),
      )
      ..add(_socket.connected.listen((_) => unawaited(check())));
    _router.routerDelegate.addListener(_onRouteChanged);
    _wasInGame = isInGameRoute(_router);
  }

  void dispose() {
    _joiningGuard?.cancel();
    _router.routerDelegate.removeListener(_onRouteChanged);
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  void _onRouteChanged() {
    final inGame = isInGameRoute(_router);
    if (inGame) _joining = false;
    final left = _wasInGame && !inGame;
    _wasInGame = inGame;
    if (left) unawaited(check());
  }

  /// Joins the first accepted challenge whose room waits for us. Safe to call
  /// at any time: it does nothing while a game is open or nobody is signed in.
  @visibleForTesting
  Future<void> check() async {
    if (_checking) {
      _again = true; // an event arrived mid-fetch: look once more afterwards
      return;
    }
    _checking = true;
    try {
      do {
        _again = false;
        await _checkOnce();
      } while (_again);
    } finally {
      _checking = false;
    }
  }

  Future<void> _checkOnce() async {
    if (_auth.state is! AuthAuthenticated) return;
    // Already in a match — never yank the player out of it.
    if (isInGameRoute(_router)) return;
    // A room we just pushed is not on the route stack yet: two accepts within
    // the same moment must not open two games.
    if (_joining) return;
    try {
      final joinable = await _repo.fetchJoinableChallenges();
      // The fetch took a moment: a match may have been opened meanwhile.
      if (isInGameRoute(_router)) return;
      for (final c in joinable) {
        if (!_handled.add(c.id)) continue;
        final challengedId = c.challengedId;
        if (challengedId != null) _repo.notifyChallengeAccepted(challengedId);
        _joining = true;
        _joiningGuard?.cancel();
        _joiningGuard = Timer(
          const Duration(seconds: 3),
          () => _joining = false,
        );
        _router.push(
          '/game',
          extra: GameRouteArgs(
            mode: c.mode,
            opponentType: 'multiplayer',
            roomId: c.roomId,
            opponentName: c.opponent,
          ),
        );
        break;
      }
    } catch (e) {
      _log.w('joinable challenges check failed: $e');
    }
  }
}
