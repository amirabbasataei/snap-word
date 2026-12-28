import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/party/cubit/party_room_cubit.dart'
    show partySeatLost;
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_rules.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_routes.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

/// Holds the player's seat in a waiting room whose page they went back from, so
/// they can look around the app until it fills up. The room socket stays open
/// (a full room only starts while everybody is connected); who sits down and
/// why the room closed become toasts, and the game opens by itself.
///
/// While another game is on screen the socket is closed: the server then counts
/// the player as away and neither charges them nor starts a game they are not
/// looking at. It is opened again when that game is left.
class PartyRoomKeeper {
  PartyRoomKeeper({
    required PartySocket socket,
    required PartyRepository repository,
    required GoRouter router,
    required OverlayState? Function() overlay,
    required Stream<void> online,
  }) : _socket = socket,
       _repository = repository,
       _router = router,
       _overlay = overlay {
    // The event socket opens on every return to the app and to the network:
    // a room socket that was given up meanwhile comes back with it.
    _onlineSub = online.listen((_) => _socket.retry());
  }

  final PartySocket _socket;
  final PartyRepository _repository;
  final GoRouter _router;
  final OverlayState? Function() _overlay;
  late final StreamSubscription<void> _onlineSub;

  StreamSubscription<PartyServerEvent>? _events;
  StreamSubscription<PartyLink>? _links;

  String? _roomId;
  bool _paused = false;

  /// Who was in the room at the last snapshot; null before the first one.
  Set<String>? _seated;

  /// The room held in the background, if any.
  String? get roomId => _roomId;

  /// Takes over from the waiting page of [roomId], which is closing.
  void keep(String roomId) {
    release();
    // Signed out, or already in another room.
    if (_socket.roomId != roomId) return;
    _roomId = roomId;
    _router.routerDelegate.addListener(_onRoute);
    _listen();
    _socket.retry();
    _onRoute();
  }

  /// Stops watching without touching the seat or the socket: a room page takes
  /// over, or the account is gone.
  void release() {
    if (_roomId == null) return;
    _router.routerDelegate.removeListener(_onRoute);
    _unlisten();
    _roomId = null;
    _paused = false;
    _seated = null;
  }

  void dispose() {
    release();
    _onlineSub.cancel();
  }

  void _listen() {
    _unlisten();
    _links = _socket.links.listen((link) {
      if (link == PartyLink.lost) unawaited(_checkSeat());
    });
    // Replays the last snapshot, and a game that started on the way here.
    _events = _socket.events.listen(_onEvent);
  }

  void _unlisten() {
    _events?.cancel();
    _links?.cancel();
    _events = null;
    _links = null;
  }

  void _onRoute() {
    final playing = isInGameRoute(_router);
    if (playing && !_paused) {
      _paused = true;
      _unlisten();
      _socket.disconnect();
    } else if (!playing && _paused) {
      _paused = false;
      unawaited(_comeBack());
    }
  }

  Future<void> _comeBack() async {
    final room = _roomId;
    if (!await _checkSeat() || room == null) return;
    _listen();
    _socket.connect(room);
  }

  /// Asks whether the seat is still there, and lets go of the room when it is
  /// not. False when there is nothing left to do for it here.
  Future<bool> _checkSeat() async {
    final room = _roomId;
    bool gone;
    try {
      gone = (await _repository.mine())?.roomId != room;
    } on PartyException {
      gone = false; // offline: the socket keeps trying
    }
    if (_roomId != room || _paused) return false;
    if (gone) _lost(PartyCopy.seatGone);
    return !gone;
  }

  void _onEvent(PartyServerEvent event) {
    switch (event) {
      case PartyRoomStateEvent(state: final room):
        room.status == PartyStatus.waiting ? _onWaiting(room) : _openGame();
      case PartyGameStartEvent():
        _openGame();
      case PartyRoomClosedEvent(:final reason):
        _lost(PartyCopy.closedReason(reason));
      case PartyErrorEvent(:final code)
          when code == partyReplaced || partySeatLost.contains(code):
        _lost(PartyCopy.closedReason(code));
      default:
        break;
    }
  }

  void _onWaiting(PartyRoomSnapshot room) {
    final before = _seated;
    _seated = {for (final p in room.players) p.id};
    if (room.startInMs > 0) {
      _say(PartyCopy.startsIn(PartyRules.seconds(room.startInMs)));
      return;
    }
    if (before == null) return;
    final joined =
        room.players
            .where((p) => !p.bot && !before.contains(p.id))
            .lastOrNull;
    if (joined == null) return;
    _say(
      PartyCopy.joinedRoom(joined.name),
      message: PartyCopy.seatsOf(room.players.length, room.settings.seats),
    );
  }

  void _openGame() {
    final room = _roomId;
    if (room == null) return;
    release();
    _router.push(PartyRoutes.game, extra: PartyGameArgs(room));
  }

  void _lost(String why) {
    release();
    _socket.disconnect();
    _say(why);
  }

  void _say(String title, {String? message}) {
    final overlay = _overlay();
    if (overlay != null) ZToast.showOn(overlay, title, message: message);
  }
}
