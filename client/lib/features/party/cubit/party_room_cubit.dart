import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_rules.dart';
import 'package:wordchain/features/party/data/party_socket.dart';

enum PartyRoomPhase {
  /// No snapshot yet.
  connecting,
  waiting,

  /// The game is on (or already over): open the game screen.
  started,

  /// The room closed, or the seat is gone; see [PartyRoomState.closedReason].
  closed,

  /// The player left.
  left,
}

/// The room's `room_closed` reason, the socket error that cost the seat, or this
/// when the server no longer knows the room.
const partyRoomGone = 'gone';

/// Socket errors that mean the player was removed from the waiting room.
const partySeatLost = {'insufficient_coins', 'already_in_room'};

class PartyRoomState extends Equatable {
  final PartyRoomPhase phase;
  final String myId;
  final PartyLink link;
  final PartyRoomSnapshot? room;

  /// The full room starts by itself in this many seconds.
  final int? startsIn;

  /// Friends invited from this screen.
  final Set<String> invited;
  final String? closedReason;

  /// The last error; [errorSeq] tells two alike apart.
  final String? errorCode;
  final String? errorMessage;
  final int errorSeq;

  const PartyRoomState({
    required this.myId,
    this.phase = PartyRoomPhase.connecting,
    this.link = PartyLink.idle,
    this.room,
    this.startsIn,
    this.invited = const {},
    this.closedReason,
    this.errorCode,
    this.errorMessage,
    this.errorSeq = 0,
  });

  /// What the waiting room screen draws; null until the first snapshot.
  PartyWaitingState? get view {
    final r = room;
    if (r == null) return null;
    final mine = r.players.indexWhere((p) => p.id == myId);
    if (mine < 0) return null;
    return PartyWaitingState(
      settings: r.settings,
      players: [
        for (var i = 0; i < r.players.length; i++)
          r.players[(mine + i) % r.players.length].player,
      ],
      hostId: r.hostId,
      code: r.settings.private ? r.code : null,
      startsIn: startsIn,
    );
  }

  PartyRoomState copyWith({
    PartyRoomPhase? phase,
    PartyLink? link,
    PartyRoomSnapshot? room,
    int? Function()? startsIn,
    Set<String>? invited,
    String? closedReason,
  }) => PartyRoomState(
    myId: myId,
    phase: phase ?? this.phase,
    link: link ?? this.link,
    room: room ?? this.room,
    startsIn: startsIn == null ? this.startsIn : startsIn(),
    invited: invited ?? this.invited,
    closedReason: closedReason ?? this.closedReason,
    errorCode: errorCode,
    errorMessage: errorMessage,
    errorSeq: errorSeq,
  );

  PartyRoomState withError(String code, [String? message]) => PartyRoomState(
    myId: myId,
    phase: phase,
    link: link,
    room: room,
    startsIn: startsIn,
    invited: invited,
    closedReason: closedReason,
    errorCode: code,
    errorMessage: message ?? errorMessageFor(code),
    errorSeq: errorSeq + 1,
  );

  @override
  List<Object?> get props => [
    phase,
    myId,
    link,
    room,
    startsIn,
    invited,
    closedReason,
    errorCode,
    errorMessage,
    errorSeq,
  ];
}

/// The waiting room. Call [enter] to open its socket. Closing the cubit leaves
/// the connection open unless the room is over: the game screen takes it over,
/// or `PartyRoomKeeper` when the player only went back. [leave] gives it up.
class PartyRoomCubit extends Cubit<PartyRoomState> {
  PartyRoomCubit({
    required PartyRepository repository,
    required PartySocket socket,
    required this.roomId,
    required String myId,
  }) : _repo = repository,
       _socket = socket,
       super(PartyRoomState(myId: myId));

  final PartyRepository _repo;
  final PartySocket _socket;
  final String roomId;

  StreamSubscription<PartyServerEvent>? _events;
  StreamSubscription<PartyLink>? _links;
  Timer? _countdown;

  void enter() {
    if (_events != null) return;
    _socket.connect(roomId);
    emit(state.copyWith(link: _socket.link));
    _links = _socket.links.listen(_onLink);
    _events = _socket.events.listen(_onEvent);
  }

  bool get _over =>
      state.phase == PartyRoomPhase.started ||
      state.phase == PartyRoomPhase.closed ||
      state.phase == PartyRoomPhase.left;

  void _onEvent(PartyServerEvent event) {
    if (isClosed || _over) return;
    switch (event) {
      case PartyRoomStateEvent(state: final room):
        room.status == PartyStatus.waiting ? _waiting(room) : _started(room);
      case PartyGameStartEvent(state: final room):
        _started(room);
      case PartyRoomClosedEvent(:final reason):
        _close(reason);
      case PartyErrorEvent(:final code):
        emit(state.withError(code));
        // The seat lives on, on the other device.
        if (code == partyReplaced) return _close(code);
        if (partySeatLost.contains(code)) {
          _socket.expectClose();
          _close(code);
        }
      default:
        break;
    }
  }

  void _waiting(PartyRoomSnapshot room) {
    _countdown?.cancel();
    final startsIn =
        room.startInMs > 0 ? PartyRules.seconds(room.startInMs) : null;
    if (startsIn != null) {
      _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
        final left = state.startsIn;
        // The server starts the game; the clock only waits for it at 1.
        if (isClosed || left == null || left <= 1) return timer.cancel();
        emit(state.copyWith(startsIn: () => left - 1));
      });
    }
    emit(
      state.copyWith(
        phase: PartyRoomPhase.waiting,
        room: room,
        startsIn: () => startsIn,
      ),
    );
  }

  void _started(PartyRoomSnapshot room) {
    _countdown?.cancel();
    emit(
      state.copyWith(
        phase: PartyRoomPhase.started,
        room: room,
        startsIn: () => null,
      ),
    );
  }

  void _close(String reason) {
    _countdown?.cancel();
    emit(
      state.copyWith(
        phase: PartyRoomPhase.closed,
        closedReason: reason,
        startsIn: () => null,
      ),
    );
  }

  void _onLink(PartyLink link) {
    if (isClosed) return;
    emit(state.copyWith(link: link));
    if (link == PartyLink.lost) unawaited(_checkGone());
  }

  /// A handshake does not say why it failed: ask whether the room is still there.
  Future<void> _checkGone() async {
    try {
      final mine = await _repo.mine();
      if (isClosed || _over || mine?.roomId == roomId) return;
      _socket.expectClose();
      _close(partyRoomGone);
    } on PartyException {
      // Offline: stay lost, [retry] is there.
    }
  }

  /// Host only; the server answers an `error` when it cannot start yet.
  void start() => _socket.start();

  /// Host only: fills the free seats, and takes one bot out again.
  void addBots(String level) => _socket.addBots(level);
  void removeBot(String botId) => _socket.removeBot(botId);

  void retry() => _socket.retry();

  void leave() {
    _countdown?.cancel();
    emit(state.copyWith(phase: PartyRoomPhase.left, startsIn: () => null));
    _socket.leave();
  }

  Future<void> invite(List<String> userIds) async {
    try {
      final invited = await _repo.invite(roomId, userIds);
      if (!isClosed) {
        emit(state.copyWith(invited: {...state.invited, ...invited}));
      }
    } on PartyException catch (e) {
      if (!isClosed) emit(state.withError(e.code, e.message));
    }
  }

  @override
  Future<void> close() {
    _countdown?.cancel();
    _events?.cancel();
    _links?.cancel();
    if (state.phase == PartyRoomPhase.closed && _socket.roomId == roomId) {
      _socket.disconnect();
    }
    return super.close();
  }
}
