import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';

class TournamentsState extends Equatable {
  final TournamentLoad load;
  final TournamentOverview overview;

  /// Persian text of a failed load that left nothing to show.
  final String? message;

  /// An open tournament the player has not looked at: the dot on the tab.
  final bool hasNew;

  const TournamentsState({
    this.load = TournamentLoad.loading,
    this.overview = const TournamentOverview(),
    this.message,
    this.hasNew = false,
  });

  @override
  List<Object?> get props => [load, overview, message, hasNew];
}

/// The app's one list of tournaments (guests included): the Tournament tab
/// draws it, Home's «تورنمنت» button follows its first night and the bottom
/// bar's dot says one of them is new. It reloads on the server's
/// `tournament_changed` event and on every socket (re)connect; a guest has no
/// socket, so the tab, Home and coming back to the app reload it too.
class TournamentsCubit extends Cubit<TournamentsState> {
  final TournamentRepository _repo;
  final SharedPreferences _prefs;
  final List<StreamSubscription<dynamic>> _subs = [];
  int _request = 0;

  /// Ids of the tournaments the player has seen.
  static const seenKey = 'tournaments_seen';
  static const _seenLimit = 200;

  TournamentsCubit(
    this._repo, {
    required SharedPreferences prefs,
    UserSocketService? socket,
  }) : _prefs = prefs,
       super(const TournamentsState()) {
    _subs.addAll(tournamentSocketReloads(socket, load));
  }

  Set<String> get _seen => (_prefs.getStringList(seenKey) ?? const []).toSet();

  bool _hasNew(TournamentOverview o) {
    final seen = _seen;
    return o.active.any((t) => !seen.contains(t.edition.id));
  }

  /// Reloads, keeping what is on screen until the answer arrives (and when it
  /// fails). Of two overlapping loads only the later one counts.
  Future<void> load() async {
    final request = ++_request;
    final had =
        state.load == TournamentLoad.loaded ||
        state.load == TournamentLoad.empty;
    if (state.load == TournamentLoad.failed) emit(const TournamentsState());
    try {
      final o = await _repo.fetchOverview();
      if (isClosed || request != _request) return;
      emit(
        TournamentsState(
          load: o.isEmpty ? TournamentLoad.empty : TournamentLoad.loaded,
          overview: o,
          hasNew: _hasNew(o),
        ),
      );
    } catch (e) {
      if (isClosed || request != _request || had) return;
      emit(
        TournamentsState(
          load: TournamentLoad.failed,
          message: e is TournamentException ? e.message : genericErrorMessage,
        ),
      );
    }
  }

  /// The player looked: at [ids], or at every open tournament listed.
  Future<void> markSeen([Iterable<String>? ids]) async {
    final looked = ids ?? [for (final t in state.overview.active) t.edition.id];
    final seen = (_prefs.getStringList(seenKey) ?? const []).toList();
    final added = [
      for (final id in looked)
        if (!seen.contains(id)) id,
    ];
    if (added.isEmpty) return;
    seen.addAll(added);
    if (seen.length > _seenLimit) seen.removeRange(0, seen.length - _seenLimit);
    await _prefs.setStringList(seenKey, seen);
    if (isClosed) return;
    emit(
      TournamentsState(
        load: state.load,
        overview: state.overview,
        message: state.message,
        hasNew: _hasNew(state.overview),
      ),
    );
  }

  @override
  Future<void> close() {
    for (final s in _subs) {
      s.cancel();
    }
    return super.close();
  }
}
