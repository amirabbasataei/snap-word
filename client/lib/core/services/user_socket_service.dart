import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:logger/logger.dart';
import 'package:wordchain/core/services/websocket_service.dart';

/// Seconds until the access token [jwt] expires (negative once expired), or
/// null when it cannot be read.
int? jwtSecondsLeft(String jwt, {DateTime? now}) {
  final parts = jwt.split('.');
  if (parts.length != 3) return null;
  try {
    final payload =
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
            as Map<String, dynamic>;
    final exp = payload['exp'];
    if (exp is! num) return null;
    final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    return exp.toInt() - nowSec;
  } catch (_) {
    return null;
  }
}

/// The signed-in player's event socket (`/api/v1/ws/user`): the server pushes
/// `challenge_accepted` and `inbox_changed` here, so nothing has to poll.
///
/// It is open only while the app is in the foreground and a player is signed
/// in, reconnects with backoff, and tells listeners on every (re)connect via
/// [connected] so they can re-fetch whatever they missed while it was down
/// (the server keeps no queue: the REST lists stay the source of truth).
class UserSocketService with WidgetsBindingObserver {
  UserSocketService({
    required Future<String?> Function() tokenProvider,
    required String Function() wsBaseUrl,
    WebSocketService? socket,
    this.pingInterval = const Duration(seconds: 25),
    this.maxUnansweredPings = 3,
    this.maxBackoff = const Duration(seconds: 30),
  }) : _tokenProvider = tokenProvider,
       _wsBaseUrl = wsBaseUrl,
       _ws = socket ?? WebSocketService();

  final Future<String?> Function() _tokenProvider;
  final String Function() _wsBaseUrl;
  final WebSocketService _ws;
  final Duration pingInterval;
  final int maxUnansweredPings;
  final Duration maxBackoff;
  final Logger _log = Logger();

  final _connected = StreamController<void>.broadcast();
  StreamSubscription<void>? _openedSub;
  StreamSubscription<void>? _closedSub;
  StreamSubscription<WebSocketEvent>? _eventsSub;

  bool _signedIn = false;
  bool _foreground = true;
  bool _started = false;
  bool _open = false;
  bool _connecting = false;
  int _attempt = 0;
  int _generation = 0;
  Timer? _retry;
  Timer? _pinger;
  int _unansweredPings = 0;

  /// Server events (`pong` is consumed here).
  Stream<WebSocketEvent> get events =>
      _ws.events.where((e) => e.type != 'pong');

  /// Fires each time the socket (re)opens.
  Stream<void> get connected => _connected.stream;

  bool get isOpen => _open;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _openedSub = _ws.opened.listen((_) => _onOpened());
    _closedSub = _ws.closed.listen((_) => _onClosed());
    _eventsSub = _ws.events.listen((_) => _unansweredPings = 0);
    _sync();
  }

  /// Called with `true` while a player is signed in.
  void setSignedIn(bool value) {
    if (_signedIn == value) return;
    _signedIn = value;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  bool get _wanted => _started && _signedIn && _foreground;

  void _sync() {
    if (_wanted) {
      if (!_open && !_connecting && _retry == null) unawaited(_connect());
    } else {
      _teardown();
    }
  }

  Future<void> _connect() async {
    _connecting = true;
    final generation = ++_generation;
    try {
      final token = await _tokenProvider();
      // Signed out / backgrounded while the token was being renewed.
      if (generation != _generation || !_wanted) return;
      if (token == null || token.isEmpty) {
        _scheduleRetry();
        return;
      }
      final base = _wsBaseUrl();
      _ws.connect('$base/api/v1/ws/user?token=$token');
    } catch (e) {
      _log.w('user socket: connect failed: $e');
      if (generation == _generation && _wanted) _scheduleRetry();
    } finally {
      _connecting = false;
    }
  }

  void _onOpened() {
    if (!_wanted) return;
    _open = true;
    _attempt = 0;
    _unansweredPings = 0;
    _pinger?.cancel();
    _pinger = Timer.periodic(pingInterval, (_) => _heartbeat());
    _connected.add(null);
  }

  void _onClosed() {
    final wasOpen = _open;
    _open = false;
    _pinger?.cancel();
    _pinger = null;
    if (!_wanted) return;
    _log.i('user socket: closed${wasOpen ? '' : ' before opening'}');
    _scheduleRetry();
  }

  /// A mobile network can drop without the socket noticing: ping, and give up
  /// on a connection that left [maxUnansweredPings] pings without any reply
  /// (every frame from the server, a `pong` included, counts as one).
  void _heartbeat() {
    if (_unansweredPings >= maxUnansweredPings) {
      _log.w('user socket: silent, reconnecting');
      _ws.disconnect();
      _open = false;
      _pinger?.cancel();
      _pinger = null;
      if (_wanted) _scheduleRetry();
      return;
    }
    _unansweredPings++;
    _ws.send({'type': 'ping'});
  }

  void _scheduleRetry() {
    _retry?.cancel();
    final seconds = 1 << (_attempt < 5 ? _attempt : 5);
    _attempt++;
    var delay = Duration(seconds: seconds);
    if (delay > maxBackoff) delay = maxBackoff;
    _retry = Timer(delay, () {
      _retry = null;
      if (_wanted && !_open && !_connecting) unawaited(_connect());
    });
  }

  void _teardown() {
    _generation++;
    _retry?.cancel();
    _retry = null;
    _pinger?.cancel();
    _pinger = null;
    _open = false;
    _attempt = 0;
    _ws.disconnect();
  }

  void dispose() {
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _started = false;
    _teardown();
    _openedSub?.cancel();
    _closedSub?.cancel();
    _eventsSub?.cancel();
    _ws.dispose();
    _connected.close();
  }
}
