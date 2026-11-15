import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/league/cubit/league_state.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/data/league_repository.dart';

/// Registration page (canvas 21a–21e): loads the league night and runs the
/// four things the page can do — take the seat, give it back, join the
/// waiting list, flip the round reminder.
class LeagueRegistrationCubit extends Cubit<LeagueRegistrationState> {
  final LeagueRepository _repo;

  /// [socket] keeps the page live: `league_changed` (a seat came free, the
  /// draw, a round opened, a result) and every socket (re)connect reload it
  /// silently, since events missed while offline are never replayed.
  LeagueRegistrationCubit(this._repo, {UserSocketService? socket})
    : super(const LeagueRegistrationState()) {
    _subs.addAll(leagueSocketReloads(socket, () => load(silent: true)));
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
    if (!silent) emit(const LeagueRegistrationState());
    try {
      final r = await _repo.fetchRegistration();
      if (isClosed) return;
      emit(
        r == null
            ? const LeagueRegistrationState(load: LeagueLoad.empty)
            : LeagueRegistrationState(load: LeagueLoad.loaded, registration: r),
      );
    } on LeagueException catch (e) {
      if (isClosed || silent) return;
      emit(
        LeagueRegistrationState(load: LeagueLoad.failed, message: e.message),
      );
    } catch (_) {
      if (isClosed || silent) return;
      emit(
        const LeagueRegistrationState(
          load: LeagueLoad.failed,
          message: genericErrorMessage,
        ),
      );
    }
  }

  Future<LeagueActionResult> register() => _act(_repo.register);
  Future<LeagueActionResult> cancel() => _act(_repo.cancelRegistration);
  Future<LeagueActionResult> joinWaitingList() => _act(_repo.joinWaitingList);
  Future<LeagueActionResult> setReminder(bool on) =>
      _act(() => _repo.setReminder(on));

  Future<LeagueActionResult> _act(
    Future<LeagueRegistration> Function() call,
  ) async {
    if (state.busy) return const LeagueActionOk();
    emit(state.copyWith(busy: true));
    try {
      final r = await call();
      if (!isClosed) emit(state.copyWith(registration: r, busy: false));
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
