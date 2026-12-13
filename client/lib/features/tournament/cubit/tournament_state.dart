import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';

/// Where a tournament page's data is: the first load, no tournament at all, a failed
/// load, or something to draw.
enum TournamentLoad { loading, empty, failed, loaded }

class TournamentRegistrationState extends Equatable {
  final TournamentLoad load;
  final TournamentRegistration? registration;

  /// Persian text of the failed load.
  final String? message;

  /// A register / cancel / waiting-list / reminder call is in flight.
  final bool busy;

  const TournamentRegistrationState({
    this.load = TournamentLoad.loading,
    this.registration,
    this.message,
    this.busy = false,
  });

  TournamentRegistrationState copyWith({
    TournamentLoad? load,
    TournamentRegistration? registration,
    String? message,
    bool? busy,
  }) => TournamentRegistrationState(
    load: load ?? this.load,
    registration: registration ?? this.registration,
    message: message ?? this.message,
    busy: busy ?? this.busy,
  );

  @override
  List<Object?> get props => [load, registration, message, busy];
}

class TournamentBracketState extends Equatable {
  final TournamentLoad load;
  final TournamentBracket? bracket;
  final String? message;
  final bool busy;

  const TournamentBracketState({
    this.load = TournamentLoad.loading,
    this.bracket,
    this.message,
    this.busy = false,
  });

  TournamentBracketState copyWith({
    TournamentLoad? load,
    TournamentBracket? bracket,
    String? message,
    bool? busy,
  }) => TournamentBracketState(
    load: load ?? this.load,
    bracket: bracket ?? this.bracket,
    message: message ?? this.message,
    busy: busy ?? this.busy,
  );

  @override
  List<Object?> get props => [load, bracket, message, busy];
}

/// What a button press ended in; the screen toasts a failure.
sealed class TournamentActionResult {
  const TournamentActionResult();
}

class TournamentActionOk extends TournamentActionResult {
  /// For `joinMyMatch`: the room to enter.
  final String? roomId;

  const TournamentActionOk({this.roomId});
}

class TournamentActionFailed extends TournamentActionResult {
  final String message;

  const TournamentActionFailed(this.message);
}

/// The subscriptions that reload a tournament page: the server's `tournament_changed`
/// event and every (re)connect of the user socket. Empty without a [socket].
List<StreamSubscription<dynamic>> tournamentSocketReloads(
  UserSocketService? socket,
  void Function() reload,
) {
  if (socket == null) return const [];
  return [
    socket.events.listen((e) {
      if (e.type == 'tournament_changed') reload();
    }),
    socket.connected.listen((_) => reload()),
  ];
}
