import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/features/party/data/party_config.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';

enum PartyListStatus {
  loading,
  loaded,
  failed,

  /// Rooms are switched off, or the server has none.
  closed,
}

class PartyListState extends Equatable {
  final PartyListStatus status;
  final PartyConfig? config;
  final List<PartyRoomSummary> rooms;

  /// The room the player already sits in, to go back to. Set even while rooms
  /// are closed: a running game finishes.
  final PartyRoomRef? myRoom;

  /// A join is under way.
  final bool joining;
  final String? errorCode;
  final String? errorMessage;

  const PartyListState({
    this.status = PartyListStatus.loading,
    this.config,
    this.rooms = const [],
    this.myRoom,
    this.joining = false,
    this.errorCode,
    this.errorMessage,
  });

  /// [errorCode] and [errorMessage] are dropped unless given.
  PartyListState copyWith({
    PartyListStatus? status,
    PartyConfig? config,
    List<PartyRoomSummary>? rooms,
    PartyRoomRef? Function()? myRoom,
    bool? joining,
    String? errorCode,
    String? errorMessage,
  }) => PartyListState(
    status: status ?? this.status,
    config: config ?? this.config,
    rooms: rooms ?? this.rooms,
    myRoom: myRoom == null ? this.myRoom : myRoom(),
    joining: joining ?? this.joining,
    errorCode: errorCode,
    errorMessage: errorMessage,
  );

  @override
  List<Object?> get props => [
    status,
    config,
    rooms,
    myRoom,
    joining,
    errorCode,
    errorMessage,
  ];
}

/// The Rooms tab: the open public rooms, the player's own room and the joins.
/// Reloads silently on `rooms_changed` and on every user-socket (re)connect.
class PartyListCubit extends Cubit<PartyListState> {
  PartyListCubit({
    required PartyRepository repository,
    required bool Function() isSignedIn,
    UserSocketService? userSocket,
  }) : _repo = repository,
       _isSignedIn = isSignedIn,
       super(const PartyListState()) {
    if (userSocket != null) {
      _subs
        ..add(
          userSocket.events.listen((e) {
            if (e.type != 'rooms_changed') return;
            if (state.status == PartyListStatus.loaded) {
              unawaited(_reloadList());
            } else {
              unawaited(load(silent: true));
            }
          }),
        )
        ..add(userSocket.connected.listen((_) => load(silent: true)));
    }
  }

  final PartyRepository _repo;
  final bool Function() _isSignedIn;
  final List<StreamSubscription<dynamic>> _subs = [];
  // Apart, so that a list reload does not throw away a full load's config and
  // room that are still on their way.
  int _request = 0;
  int _listRequest = 0;

  /// [silent] keeps what is on screen until the answer arrives, and keeps a
  /// loaded list when the reload fails.
  Future<void> load({bool silent = false}) async {
    final request = ++_request;
    if (!silent) emit(state.copyWith(status: PartyListStatus.loading));
    final keep = silent && state.status == PartyListStatus.loaded;

    PartyConfig? config;
    try {
      config = await _repo.config();
    } on PartyException {
      config = null;
    }
    final mine = await _fetchMine();
    if (isClosed || request != _request) return;

    if (config == null && keep) return;
    if (config == null || !config.enabled) {
      emit(
        state.copyWith(
          status: PartyListStatus.closed,
          config: config,
          rooms: const [],
          myRoom: mine,
        ),
      );
      return;
    }
    emit(state.copyWith(config: config, myRoom: mine));
    await _fetchList(keep: keep);
  }

  Future<void> _reloadList() => _fetchList(keep: true);

  Future<void> _fetchList({required bool keep}) async {
    final request = ++_listRequest;
    try {
      final list = await _repo.list();
      if (isClosed || request != _listRequest) return;
      emit(
        state.copyWith(status: PartyListStatus.loaded, rooms: list.rooms),
      );
    } on PartyException catch (e) {
      if (isClosed || request != _listRequest) return;
      if (e.isDisabled) {
        _emitClosed();
      } else if (!keep) {
        emit(
          state.copyWith(
            status: PartyListStatus.failed,
            errorCode: e.code,
            errorMessage: e.message,
          ),
        );
      }
    }
  }

  void _emitClosed() =>
      emit(state.copyWith(status: PartyListStatus.closed, rooms: const []));

  /// The new value of [PartyListState.myRoom], or null to keep the current one
  /// (the question failed).
  Future<PartyRoomRef? Function()?> _fetchMine() async {
    if (!_isSignedIn()) return () => null;
    try {
      final room = await _repo.mine();
      return () => room;
    } on PartyException {
      return null;
    }
  }

  /// Each join answers the room to open, or null with the reason in the state.
  Future<PartyRoomRef?> quickJoin() => _join(_repo.quickJoin);

  Future<PartyRoomRef?> join(String roomId) => _join(() => _repo.join(roomId));

  Future<PartyRoomRef?> joinByCode(String code) =>
      _join(() => _repo.joinByCode(code));

  Future<PartyRoomRef?> _join(Future<PartyRoomRef> Function() request) async {
    if (state.joining) return null;
    emit(state.copyWith(joining: true));
    try {
      final room = await request();
      if (!isClosed) {
        emit(state.copyWith(joining: false, myRoom: () => room));
      }
      return room;
    } on PartyException catch (e) {
      if (isClosed) return null;
      PartyRoomRef? Function()? mine;
      switch (e.code) {
        case 'rooms_disabled':
          _emitClosed();
        case 'room_full' || 'room_started' || 'room_not_found':
          await _reloadList(); // the list is behind
        case 'already_in_room':
          mine = await _fetchMine();
      }
      // Said last, so that no reload wipes it before it is read.
      if (!isClosed) {
        emit(
          state.copyWith(
            joining: false,
            myRoom: mine,
            errorCode: e.code,
            errorMessage: e.message,
          ),
        );
      }
      return null;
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
