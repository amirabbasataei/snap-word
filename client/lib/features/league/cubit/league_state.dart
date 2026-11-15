import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/features/league/data/league_models.dart';

/// Where a league page's data is: the first load, no league at all, a failed
/// load, or something to draw.
enum LeagueLoad { loading, empty, failed, loaded }

class LeagueRegistrationState extends Equatable {
  final LeagueLoad load;
  final LeagueRegistration? registration;

  /// Persian text of the failed load.
  final String? message;

  /// A register / cancel / waiting-list / reminder call is in flight.
  final bool busy;

  const LeagueRegistrationState({
    this.load = LeagueLoad.loading,
    this.registration,
    this.message,
    this.busy = false,
  });

  LeagueRegistrationState copyWith({
    LeagueLoad? load,
    LeagueRegistration? registration,
    String? message,
    bool? busy,
  }) => LeagueRegistrationState(
    load: load ?? this.load,
    registration: registration ?? this.registration,
    message: message ?? this.message,
    busy: busy ?? this.busy,
  );

  @override
  List<Object?> get props => [load, registration, message, busy];
}

class LeagueBracketState extends Equatable {
  final LeagueLoad load;
  final LeagueBracket? bracket;
  final String? message;
  final bool busy;

  const LeagueBracketState({
    this.load = LeagueLoad.loading,
    this.bracket,
    this.message,
    this.busy = false,
  });

  LeagueBracketState copyWith({
    LeagueLoad? load,
    LeagueBracket? bracket,
    String? message,
    bool? busy,
  }) => LeagueBracketState(
    load: load ?? this.load,
    bracket: bracket ?? this.bracket,
    message: message ?? this.message,
    busy: busy ?? this.busy,
  );

  @override
  List<Object?> get props => [load, bracket, message, busy];
}

/// What a button press ended in; the screen toasts a failure.
sealed class LeagueActionResult {
  const LeagueActionResult();
}

class LeagueActionOk extends LeagueActionResult {
  /// For `joinMyMatch`: the room to enter.
  final String? roomId;

  const LeagueActionOk({this.roomId});
}

class LeagueActionFailed extends LeagueActionResult {
  final String message;

  const LeagueActionFailed(this.message);
}

/// The subscriptions that reload a league page: the server's `league_changed`
/// event and every (re)connect of the user socket. Empty without a [socket].
List<StreamSubscription<dynamic>> leagueSocketReloads(
  UserSocketService? socket,
  void Function() reload,
) {
  if (socket == null) return const [];
  return [
    socket.events.listen((e) {
      if (e.type == 'league_changed') reload();
    }),
    socket.connected.listen((_) => reload()),
  ];
}
