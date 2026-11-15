import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/league/cubit/league_state.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/data/league_repository.dart';

/// Bracket page (canvas 21g–21k): loads the tree and runs the two actions of
/// its bottom button — enter the player's duel, claim the cup.
class LeagueBracketCubit extends Cubit<LeagueBracketState> {
  final LeagueRepository _repo;
  final DateTime Function() _now;

  /// [socket]: see `LeagueRegistrationCubit`. [now] is the device clock (the
  /// start-of-round wake-up below).
  LeagueBracketCubit(
    this._repo, {
    UserSocketService? socket,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const LeagueBracketState()) {
    _subs.addAll(leagueSocketReloads(socket, () => load(silent: true)));
  }

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _wake;

  /// The server marks a round live on its own clock and sends `league_changed`
  /// when it opens, but an event can be missed (socket down, backgrounded), so
  /// the page also reloads itself when the next round is due: «شروع بازی»
  /// turns on without a tap. While the server still says «upcoming» (this
  /// clock is ahead, or its tick has not run) it asks again every 3 s.
  void _scheduleWake() {
    _wake?.cancel();
    final round = state.bracket?.currentRound;
    if (round == null || round.status != LeagueRoundStatus.upcoming) return;
    var wait = round.startsAt.difference(_now()) + const Duration(seconds: 1);
    if (wait < const Duration(seconds: 3)) wait = const Duration(seconds: 3);
    _wake = Timer(wait, () => load(silent: true));
  }

  @override
  Future<void> close() {
    _wake?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    return super.close();
  }

  Future<void> load({bool silent = false}) async {
    if (!silent) emit(const LeagueBracketState());
    try {
      final b = await _repo.fetchBracket();
      if (isClosed) return;
      emit(
        b == null
            ? const LeagueBracketState(load: LeagueLoad.empty)
            : LeagueBracketState(load: LeagueLoad.loaded, bracket: b),
      );
      _scheduleWake();
    } on LeagueException catch (e) {
      if (isClosed || silent) return;
      emit(LeagueBracketState(load: LeagueLoad.failed, message: e.message));
    } catch (_) {
      if (isClosed || silent) return;
      emit(
        const LeagueBracketState(
          load: LeagueLoad.failed,
          message: genericErrorMessage,
        ),
      );
    }
  }

  Future<LeagueActionResult> joinMyMatch() async {
    if (state.busy) return const LeagueActionOk();
    emit(state.copyWith(busy: true));
    try {
      final room = await _repo.joinMyMatch();
      if (!isClosed) emit(state.copyWith(busy: false));
      return LeagueActionOk(roomId: room);
    } on LeagueException catch (e) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return LeagueActionFailed(e.message);
    } catch (_) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return const LeagueActionFailed(genericErrorMessage);
    }
  }

  Future<LeagueActionResult> claimPrize() async {
    if (state.busy) return const LeagueActionOk();
    emit(state.copyWith(busy: true));
    try {
      final b = await _repo.claimPrize();
      if (!isClosed) emit(state.copyWith(bracket: b, busy: false));
      return const LeagueActionOk();
    } on LeagueException catch (e) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return LeagueActionFailed(e.message);
    } catch (_) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return const LeagueActionFailed(genericErrorMessage);
    }
  }
}
