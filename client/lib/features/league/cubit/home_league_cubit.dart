import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/features/league/cubit/league_state.dart';
import 'package:wordchain/features/league/data/home_league.dart';
import 'package:wordchain/features/league/data/league_repository.dart';

/// Feeds the Home league button: the module for the current edition, or null
/// (the usual «حریف هوشمند» shows). Keeps the last answer when a reload fails.
class HomeLeagueCubit extends Cubit<HomeLeagueModule?> {
  final LeagueRepository _repo;
  final DateTime Function() _now;
  final List<StreamSubscription<dynamic>> _subs = [];

  HomeLeagueCubit(
    this._repo, {
    UserSocketService? socket,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(null) {
    _subs.addAll(leagueSocketReloads(socket, load));
  }

  Future<void> load() async {
    try {
      final r = await _repo.fetchRegistration();
      if (isClosed) return;
      emit(r == null ? null : HomeLeagueModule.from(r, _now()));
    } catch (_) {
      // Best-effort, like the rest of Home: the button keeps what it had.
    }
  }

  @override
  Future<void> close() {
    for (final s in _subs) {
      s.cancel();
    }
    return super.close();
  }
}
