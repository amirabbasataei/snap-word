import 'dart:async';

import 'package:logger/logger.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';

/// Where the room socket stands.
enum PartyLink {
  /// Not connected to any room.
  idle,

  /// The first handshake is under way.
  connecting,
  open,

  /// The connection was lost and is being retried.
  reconnecting,

  /// Retried for the whole grace without success.
  lost,

  /// The server closed it on purpose (the room closed, or the player was
  /// taken out); nothing to retry.
  ended,
}

/// The group room socket (`/api/v1/ws/party/:roomID`), on its own
/// [WebSocketService] so it never touches the 1v1 game socket.
///
/// A lost connection is retried with backoff (1, 2, 4, 8, 8… seconds) for the
/// server's reconnect grace; the server answers a reconnect with a full
/// `room_state`. [events] replays everything since the last snapshot, so a
/// screen that starts listening late (the game, after the waiting room) misses
/// nothing.
class PartySocket {
  PartySocket({
    required WebSocketService socket,
    required Future<String?> Function() tokenProvider,
    required String Function() wsBaseUrl,
    Duration Function()? grace,
    this.maxBackoff = const Duration(
      seconds: GameConstants.partyReconnectMaxBackoffSec,
    ),
    this.connectTimeout = const Duration(
      seconds: GameConstants.partyConnectTimeoutSec,
    ),
    this.pingInterval = const Duration(seconds: GameConstants.partyPingSec),
    this.maxUnansweredPings = GameConstants.partyMaxUnansweredPings,
  }) : _ws = socket,
       _tokenProvider = tokenProvider,
       _wsBaseUrl = wsBaseUrl,
       _grace =
           grace ??
           (() => const Duration(seconds: GameConstants.partyReconnectSec)) {
    _openedSub = _ws.opened.listen((_) => _onOpened());
    _closedSub = _ws.closed.listen((_) => _onClosed());
    _eventsSub = _ws.events.listen(_onMessage);
  }

  final WebSocketService _ws;
  final Future<String?> Function() _tokenProvider;
  final String Function() _wsBaseUrl;
  final Duration Function() _grace;
  final Duration maxBackoff;
  final Duration connectTimeout;
  final Duration pingInterval;
  final int maxUnansweredPings;
  final Logger _log = Logger();

  late final StreamSubscription<void> _openedSub;
  late final StreamSubscription<void> _closedSub;
  late final StreamSubscription<WebSocketEvent> _eventsSub;

  final _live = StreamController<PartyServerEvent>.broadcast();
  final _links = StreamController<PartyLink>.broadcast();

  /// The last snapshot and what came after it.
  final List<PartyServerEvent> _backlog = [];

  String? _roomId;
  PartyLink _link = PartyLink.idle;
  bool _expectClose = false;
  int _attempt = 0;
  int _generation = 0;
  int _unansweredPings = 0;
  Timer? _retry;
  Timer? _graceTimer;
  Timer? _attemptTimer;
  Timer? _pinger;

  String? get roomId => _roomId;
  PartyLink get link => _link;
  Stream<PartyLink> get links => _links.stream;

  Stream<PartyServerEvent> get events => Stream.multi((listener) {
    for (final event in _backlog) {
      listener.add(event);
    }
    final sub = _live.stream.listen(listener.add);
    listener.onCancel = sub.cancel;
  });

  bool get _trying =>
      _link == PartyLink.connecting || _link == PartyLink.reconnecting;

  /// Opens [roomId]'s socket; a no-op while it is open or being opened.
  void connect(String roomId) {
    if (_roomId == roomId && (_trying || _link == PartyLink.open)) return;
    disconnect();
    _roomId = roomId;
    _setLink(PartyLink.connecting);
    _startTrying();
  }

  /// Tries again after [PartyLink.lost].
  void retry() {
    if (_link != PartyLink.lost) return;
    _setLink(PartyLink.reconnecting);
    _startTrying();
  }

  void _startTrying() {
    _attempt = 0;
    _startGrace();
    unawaited(_open());
  }

  void _startGrace() {
    _graceTimer?.cancel();
    _graceTimer = Timer(_grace(), () {
      _log.w('party socket: gave up on room $_roomId');
      _stopTimers();
      _ws.disconnect();
      _setLink(PartyLink.lost);
    });
  }

  Future<void> _open() async {
    final generation = ++_generation;
    String? token;
    try {
      token = await _tokenProvider();
    } catch (e) {
      _log.w('party socket: no token: $e');
    }
    if (generation != _generation || !_trying) return;
    if (token == null || token.isEmpty) {
      _scheduleRetry();
      return;
    }
    // A handshake that hangs reports nothing: give it up and try again.
    _attemptTimer?.cancel();
    _attemptTimer = Timer(connectTimeout, () {
      _ws.disconnect();
      _scheduleRetry();
    });
    _ws.connect('${_wsBaseUrl()}/api/v1/ws/party/$_roomId?token=$token');
  }

  void _scheduleRetry() {
    _attemptTimer?.cancel();
    _retry?.cancel();
    var delay = Duration(seconds: 1 << (_attempt < 4 ? _attempt : 4));
    if (delay > maxBackoff) delay = maxBackoff;
    _attempt++;
    _retry = Timer(delay, () {
      if (_trying) unawaited(_open());
    });
  }

  void _onOpened() {
    if (!_trying) return;
    _retry?.cancel();
    _graceTimer?.cancel();
    _attemptTimer?.cancel();
    _attempt = 0;
    _unansweredPings = 0;
    _pinger?.cancel();
    _pinger = Timer.periodic(pingInterval, (_) => _heartbeat());
    _setLink(PartyLink.open);
  }

  void _onClosed() {
    if (_link != PartyLink.open && !_trying) return;
    _pinger?.cancel();
    if (_expectClose) {
      _end();
    } else {
      _lose();
    }
  }

  void _lose() {
    if (_link == PartyLink.open) {
      _setLink(PartyLink.reconnecting);
      _startGrace();
    }
    _scheduleRetry();
  }

  /// A mobile network can drop without the socket noticing.
  void _heartbeat() {
    if (_unansweredPings >= maxUnansweredPings) {
      _log.w('party socket: silent, reconnecting');
      _pinger?.cancel();
      _ws.disconnect();
      _lose();
      return;
    }
    _unansweredPings++;
    _ws.send({'type': 'ping'});
  }

  void _onMessage(WebSocketEvent message) {
    _unansweredPings = 0;
    final PartyServerEvent? event;
    try {
      event = PartyServerEvent.parse(message.data);
    } catch (e) {
      _log.w('party socket: bad "${message.type}" message: $e');
      return;
    }
    if (event == null || event is PartyPongEvent) return;
    switch (event) {
      case PartyRoomStateEvent():
      case PartyGameStartEvent():
        _backlog
          ..clear()
          ..add(event);
      case PartyTimerEvent():
        if (_backlog.isNotEmpty && _backlog.last is PartyTimerEvent) {
          _backlog.removeLast();
        }
        _backlog.add(event);
      case PartyRoomClosedEvent():
        _backlog.add(event);
        _expectClose = true;
      // Said once; a late listener must not hear them again.
      case PartyTauntEvent():
      case PartyTauntRejectedEvent():
      case PartyErrorEvent():
        break;
      default:
        _backlog.add(event);
    }
    _live.add(event);
    // Another device took the seat: coming back would take it from that one,
    // for ever. Stop at once, without waiting for the server's close.
    if (event is PartyErrorEvent && event.code == partyReplaced) _end();
  }

  /// The server is about to close this socket on purpose: do not reconnect.
  void expectClose() {
    _expectClose = true;
    if (_trying) _end();
  }

  void _end() {
    _stopTimers();
    _ws.disconnect();
    _setLink(PartyLink.ended);
  }

  void _stopTimers() {
    _generation++;
    _retry?.cancel();
    _graceTimer?.cancel();
    _attemptTimer?.cancel();
    _pinger?.cancel();
  }

  /// Drops the connection and forgets the room.
  void disconnect() {
    _stopTimers();
    _ws.disconnect();
    _expectClose = false;
    _backlog.clear();
    _roomId = null;
    _setLink(PartyLink.idle);
  }

  void _setLink(PartyLink link) {
    if (_link == link) return;
    _link = link;
    _links.add(link);
  }

  bool _send(Map<String, dynamic> message) {
    if (_link != PartyLink.open) return false;
    _ws.send(message);
    return true;
  }

  bool start() => _send({'type': 'start'});

  /// Host only, while waiting: a bot of [level] in every free seat.
  bool addBots(String level) => _send({'type': 'add_bots', 'level': level});
  bool removeBot(String botId) =>
      _send({'type': 'remove_bot', 'player_id': botId});
  bool submitWord(String word) => _send({'type': 'submit_word', 'word': word});
  bool chooseNext(String playerId) =>
      _send({'type': 'choose_next', 'player_id': playerId});
  bool sendTaunt(String tauntId) =>
      _send({'type': 'send_taunt', 'taunt': tauntId});

  /// A subscriber's own words; the server turns it down for anybody else.
  bool sendMessage(String text) =>
      _send({'type': 'send_message', 'text': text});
  bool rematch() => _send({'type': 'rematch'});

  /// Leaves the room for good. With no connection the server frees the seat
  /// after its reconnect grace.
  void leave() {
    _send({'type': 'leave'});
    disconnect();
  }

  void dispose() {
    disconnect();
    _openedSub.cancel();
    _closedSub.cancel();
    _eventsSub.cancel();
    _ws.dispose();
    _live.close();
    _links.close();
  }
}
