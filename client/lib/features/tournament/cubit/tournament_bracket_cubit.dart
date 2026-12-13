import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';

/// Bracket page (canvas 21g–21k): loads the tree and runs the two actions of
/// its bottom button — enter the player's duel, claim the cup.
class TournamentBracketCubit extends Cubit<TournamentBracketState> {
  final TournamentRepository _repo;
  final String id;
  final DateTime Function() _now;

  /// [socket]: see `TournamentRegistrationCubit`. [now] is the device clock (the
  /// start-of-round wake-up below).
  TournamentBracketCubit(
    this._repo,
    this.id, {
    UserSocketService? socket,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const TournamentBracketState()) {
    _subs.addAll(tournamentSocketReloads(socket, () => load(silent: true)));
  }

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _wake;

  /// The server marks a round live on its own clock and sends `tournament_changed`
  /// when it opens, but an event can be missed (socket down, backgrounded), so
  /// the page also reloads itself when the next round is due: «شروع بازی»
  /// turns on without a tap. While the server still says «upcoming» (this
  /// clock is ahead, or its tick has not run) it asks again every 3 s.
  void _scheduleWake() {
    _wake?.cancel();
    final round = state.bracket?.currentRound;
    if (round == null || round.status != TournamentRoundStatus.upcoming) return;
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
    if (!silent) emit(const TournamentBracketState());
    try {
      final b = await _repo.fetchBracket(id);
      if (isClosed) return;
      emit(
        b == null
            ? const TournamentBracketState(load: TournamentLoad.empty)
            : TournamentBracketState(load: TournamentLoad.loaded, bracket: b),
      );
      _scheduleWake();
    } on TournamentException catch (e) {
      if (isClosed || silent) return;
      emit(
        TournamentBracketState(load: TournamentLoad.failed, message: e.message),
      );
    } catch (_) {
      if (isClosed || silent) return;
      emit(
        const TournamentBracketState(
          load: TournamentLoad.failed,
          message: genericErrorMessage,
        ),
      );
    }
  }

  Future<TournamentActionResult> joinMyMatch() async {
    if (state.busy) return const TournamentActionOk();
    emit(state.copyWith(busy: true));
    try {
      final room = await _repo.joinMyMatch(id);
      if (!isClosed) emit(state.copyWith(busy: false));
      return TournamentActionOk(roomId: room);
    } on TournamentException catch (e) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return TournamentActionFailed(e.message);
    } catch (_) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return const TournamentActionFailed(genericErrorMessage);
    }
  }

  Future<TournamentActionResult> claimPrize() async {
    if (state.busy) return const TournamentActionOk();
    emit(state.copyWith(busy: true));
    try {
      final b = await _repo.claimPrize(id);
      if (!isClosed) emit(state.copyWith(bracket: b, busy: false));
      return const TournamentActionOk();
    } on TournamentException catch (e) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return TournamentActionFailed(e.message);
    } catch (_) {
      if (!isClosed) emit(state.copyWith(busy: false));
      return const TournamentActionFailed(genericErrorMessage);
    }
  }
}
