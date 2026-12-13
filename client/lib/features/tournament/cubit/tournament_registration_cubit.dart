import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';

/// Registration page (canvas 21a–21e): loads the tournament night and runs the
/// four things the page can do — take the seat, give it back, join the
/// waiting list, flip the round reminder.
class TournamentRegistrationCubit extends Cubit<TournamentRegistrationState> {
  final TournamentRepository _repo;
  final String id;

  /// [socket] keeps the page live: `tournament_changed` (a seat came free, the
  /// draw, a round opened, a result) and every socket (re)connect reload it
  /// silently, since events missed while offline are never replayed.
  TournamentRegistrationCubit(this._repo, this.id, {UserSocketService? socket})
    : super(const TournamentRegistrationState()) {
    _subs.addAll(tournamentSocketReloads(socket, () => load(silent: true)));
  }

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  Future<void> close() {
    for (final s in _subs) {
      s.cancel();
    }
    return super.close();
  }

  /// [silent] keeps what is on screen while it reloads, and keeps it when the
  /// reload fails.
  Future<void> load({bool silent = false}) async {
    if (!silent) emit(const TournamentRegistrationState());
    try {
      final r = await _repo.fetchRegistration(id);
      if (isClosed) return;
      emit(
        r == null
            ? const TournamentRegistrationState(load: TournamentLoad.empty)
            : TournamentRegistrationState(
              load: TournamentLoad.loaded,
              registration: r,
            ),
      );
    } on TournamentException catch (e) {
      if (isClosed || silent) return;
      emit(
        TournamentRegistrationState(
          load: TournamentLoad.failed,
          message: e.message,
        ),
      );
    } catch (_) {
      if (isClosed || silent) return;
      emit(
        const TournamentRegistrationState(
          load: TournamentLoad.failed,
          message: genericErrorMessage,
        ),
      );
    }
  }

  Future<TournamentActionResult> register() => _act(() => _repo.register(id));
  Future<TournamentActionResult> cancel() =>
      _act(() => _repo.cancelRegistration(id));
  Future<TournamentActionResult> joinWaitingList() =>
      _act(() => _repo.joinWaitingList(id));
  Future<TournamentActionResult> setReminder(bool on) =>
      _act(() => _repo.setReminder(id, on));

  Future<TournamentActionResult> _act(
    Future<TournamentRegistration> Function() call,
  ) async {
    if (state.busy) return const TournamentActionOk();
    emit(state.copyWith(busy: true));
    try {
      final r = await call();
      if (!isClosed) emit(state.copyWith(registration: r, busy: false));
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
