import 'dart:async';

import 'package:flutter/material.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/view/widgets/z_wait_opponent.dart';

/// Sits in front of a multiplayer match and shows [ZWaitOpponentView] while
/// the room waits for its second player; once that is over [builder] draws the
/// match (or its error / result) as before.
///
/// What triggers each look (canvas 22a–22d):
/// - **waiting** — the bloc is still `GameLoading`/`GameInitial` (no
///   `game_start` yet). The screen stays hidden for
///   [GameConstants.roomWaitRevealDelay], so a `game_start` that arrives right
///   away never flashes it. The countdown mirrors the server's room timeout.
/// - **found** — `game_start` arrived while the waiting screen was showing:
///   it stays for [GameConstants.roomFoundHold] (or until «شروع بازی») and the
///   match opens. A match that started within the reveal delay skips it.
/// - **timeout** — the countdown reached 0 (the button waits another period)
///   or the server cancelled the room (`match_cancelled` /
///   `opponent_unavailable`, no coins charged; nothing left to wait for).
class ZWaitOpponentGate extends StatefulWidget {
  final GameState state;

  /// The invited friend's name, known before `game_start` (friend challenges);
  /// replaced by the server's name once the match starts.
  final String opponentName;

  /// Leave the room (✕ and «بی‌خیال»).
  final VoidCallback onCancel;

  /// Everything that is not the waiting screen.
  final WidgetBuilder builder;

  const ZWaitOpponentGate({
    super.key,
    required this.state,
    required this.opponentName,
    required this.onCancel,
    required this.builder,
  });

  @override
  State<ZWaitOpponentGate> createState() => _ZWaitOpponentGateState();
}

class _ZWaitOpponentGateState extends State<ZWaitOpponentGate> {
  static const _total = GameConstants.roomWaitTimeoutSec;

  late final Timer _timer;
  late final Timer _revealTimer;
  Timer? _foundTimer;
  int _remaining = _total;
  bool _revealed = false;

  /// The match started while the waiting screen was up: show 22c, then open it.
  bool _found = false;
  bool _foundDone = false;

  static bool _isWaiting(GameState s) => s is GameLoading || s is GameInitial;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_isWaiting(widget.state) && _remaining > 0) {
        setState(() => _remaining--);
      }
    });
    _revealTimer = Timer(GameConstants.roomWaitRevealDelay, () {
      if (mounted) setState(() => _revealed = true);
    });
  }

  @override
  void didUpdateWidget(ZWaitOpponentGate old) {
    super.didUpdateWidget(old);
    if (_isWaiting(old.state) && widget.state is GameActive && _revealed) {
      _found = true;
      _foundTimer = Timer(GameConstants.roomFoundHold, _openMatch);
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    _revealTimer.cancel();
    _foundTimer?.cancel();
    super.dispose();
  }

  void _openMatch() {
    _foundTimer?.cancel();
    if (mounted) setState(() => _foundDone = true);
  }

  void _waitMore() => setState(() => _remaining = _total);

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final auth = getIt<AuthCubit>().state;
    final myName = auth is AuthAuthenticated ? auth.username : '';

    ZWaitOpponentView view(
      ZWaitPhase phase, {
      String? opponent,
      bool canWaitMore = true,
    }) => ZWaitOpponentView(
      phase: phase,
      secondsLeft: _remaining,
      totalSeconds: _total,
      myName: myName,
      opponentName: opponent ?? widget.opponentName,
      canWaitMore: canWaitMore,
      onCancel: widget.onCancel,
      onStart: _openMatch,
      onWaitMore: _waitMore,
    );

    if (_isWaiting(s)) {
      if (!_revealed) {
        return Scaffold(backgroundColor: context.z.paper);
      }
      return view(_remaining == 0 ? ZWaitPhase.timeout : ZWaitPhase.waiting);
    }
    if (s is GameError && s.opponentUnavailable) {
      return view(ZWaitPhase.timeout, canWaitMore: false);
    }
    if (s is GameActive && _found && !_foundDone) {
      return view(ZWaitPhase.found, opponent: s.opponentUsername);
    }
    return widget.builder(context);
  }
}
