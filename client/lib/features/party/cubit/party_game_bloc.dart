import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/features/party/cubit/party_game_state.dart';
import 'package:wordchain/features/party/cubit/party_room_cubit.dart'
    show partyRoomGone;
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';

export 'package:wordchain/features/party/cubit/party_game_state.dart';

sealed class PartyGameEvent {
  const PartyGameEvent();
}

/// Opens the room's socket (or takes it over from the waiting room).
final class PartyGameOpened extends PartyGameEvent {
  const PartyGameOpened();
}

final class PartyWordSubmitted extends PartyGameEvent {
  final String word;
  const PartyWordSubmitted(this.word);
}

final class PartyNextChosen extends PartyGameEvent {
  final String playerId;
  const PartyNextChosen(this.playerId);
}

final class PartyTauntSent extends PartyGameEvent {
  final String tauntId;
  const PartyTauntSent(this.tauntId);
}

/// A message the player wrote (a subscriber perk).
final class PartyMessageSent extends PartyGameEvent {
  final String text;
  const PartyMessageSent(this.text);
}

final class PartyRematchRequested extends PartyGameEvent {
  const PartyRematchRequested();
}

final class PartyGameLeft extends PartyGameEvent {
  const PartyGameLeft();
}

final class PartyReconnectRequested extends PartyGameEvent {
  const PartyReconnectRequested();
}

final class _ServerSaid extends PartyGameEvent {
  final PartyServerEvent message;
  const _ServerSaid(this.message);
}

final class _LinkChanged extends PartyGameEvent {
  final PartyLink link;
  const _LinkChanged(this.link);
}

final class _RoomGone extends PartyGameEvent {
  const _RoomGone();
}

/// The running game of a room and its result. The server decides everything:
/// the bloc reduces its messages ([reducePartyGame]) and sends the player's
/// moves.
class PartyGameBloc extends Bloc<PartyGameEvent, PartyGameState> {
  PartyGameBloc({
    required PartyRepository repository,
    required PartySocket socket,
    required this.roomId,
    required String myId,
  }) : _repo = repository,
       _socket = socket,
       super(PartyGameState(myId: myId)) {
    on<PartyGameOpened>(_onOpened);
    on<_ServerSaid>(_onServer);
    on<_LinkChanged>(_onLink);
    on<_RoomGone>(
      (_, emit) => emit(
        reducePartyGame(state, const PartyRoomClosedEvent(partyRoomGone)),
      ),
    );
    on<PartyWordSubmitted>(_onWord);
    on<PartyNextChosen>(_onChoose);
    on<PartyTauntSent>((e, _) => _socket.sendTaunt(e.tauntId));
    on<PartyMessageSent>((e, _) => _socket.sendMessage(e.text));
    on<PartyRematchRequested>((_, _) {
      if (state.phase == PartyGamePhase.finished &&
          state.closedReason == null) {
        _socket.rematch();
      }
    });
    on<PartyGameLeft>((_, emit) {
      emit(state.copyWith(phase: PartyGamePhase.left));
      _socket.leave();
    });
    on<PartyReconnectRequested>((_, _) => _socket.retry());
  }

  final PartyRepository _repo;
  final PartySocket _socket;
  final String roomId;

  StreamSubscription<PartyServerEvent>? _events;
  StreamSubscription<PartyLink>? _links;

  void _onOpened(PartyGameOpened event, Emitter<PartyGameState> emit) {
    if (_events != null) return;
    _socket.connect(roomId);
    emit(state.copyWith(link: _socket.link));
    _links = _socket.links.listen((l) => add(_LinkChanged(l)));
    _events = _socket.events.listen((m) => add(_ServerSaid(m)));
  }

  void _onServer(_ServerSaid event, Emitter<PartyGameState> emit) {
    if (state.phase == PartyGamePhase.left) return;
    final next = reducePartyGame(state, event.message);
    if (next.phase == PartyGamePhase.removed &&
        state.phase != PartyGamePhase.removed) {
      _socket.expectClose();
    }
    emit(next);
  }

  void _onLink(_LinkChanged event, Emitter<PartyGameState> emit) {
    emit(state.copyWith(link: event.link));
    if (event.link == PartyLink.lost) unawaited(_checkGone());
  }

  /// A handshake does not say why it failed: ask whether the room is still
  /// there. After a game the player no longer counts as sitting in it.
  Future<void> _checkGone() async {
    try {
      final mine = await _repo.mine();
      if (!isClosed && mine?.roomId != roomId) add(const _RoomGone());
    } on PartyException {
      // Offline: stay lost, a reconnect can be asked for.
    }
  }

  void _onWord(PartyWordSubmitted event, Emitter<PartyGameState> emit) {
    final table = state.table;
    final word = event.word.trim();
    if (state.phase != PartyGamePhase.playing ||
        table == null ||
        !table.isMyTurn ||
        table.choosing ||
        word.isEmpty) {
      return;
    }
    _socket.submitWord(word);
  }

  void _onChoose(PartyNextChosen event, Emitter<PartyGameState> emit) {
    if (state.table?.canChoose(event.playerId) ?? false) {
      _socket.chooseNext(event.playerId);
    }
  }

  @override
  Future<void> close() {
    _events?.cancel();
    _links?.cancel();
    // The waiting room takes the connection over after a rematch.
    if (state.phase != PartyGamePhase.waitingRoom && _socket.roomId == roomId) {
      _socket.disconnect();
    }
    return super.close();
  }
}
