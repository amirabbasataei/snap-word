import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';

/// A scripted server for the party's data and state tests: a REST adapter and a
/// room socket. The JSON here is the shape `internal/party/messages.go` and
/// `service/party.go` write.

/// A scriptable channel: the test plays the server side.
class FakeChannel extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  FakeChannel(this.uri);

  final Uri uri;
  final _incoming = StreamController<dynamic>();
  final _ready = Completer<void>();
  final sent = <Map<String, dynamic>>[];
  bool sinkClosed = false;

  void open() => _ready.complete();
  void failHandshake() {
    _ready.completeError(Exception('404'));
    _incoming.close();
  }

  void says(Map<String, dynamic> message) => _incoming.add(jsonEncode(message));
  void serverCloses() => _incoming.close();

  /// What the client sent, without the heartbeat.
  List<Map<String, dynamic>> get moves =>
      sent.where((m) => m['type'] != 'ping').toList();

  @override
  Future<void> get ready => _ready.future;
  @override
  Stream<dynamic> get stream => _incoming.stream;
  @override
  WebSocketSink get sink => _Sink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
}

class _Sink implements WebSocketSink {
  _Sink(this.c);
  final FakeChannel c;
  @override
  void add(dynamic data) =>
      c.sent.add(jsonDecode(data as String) as Map<String, dynamic>);
  @override
  Future<void> close([int? closeCode, String? closeReason]) async =>
      c.sinkClosed = true;
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) async {}
  @override
  Future<void> get done async {}
}

/// The room socket with every channel it opened.
class FakeRoomSocket {
  FakeRoomSocket({String? token = 'tok'}) {
    socket = PartySocket(
      socket: WebSocketService(
        channelFactory: (uri) {
          final channel = FakeChannel(uri);
          channels.add(channel);
          return channel;
        },
      ),
      tokenProvider: () async => token,
      wsBaseUrl: () => 'wss://example.test',
    );
  }

  final channels = <FakeChannel>[];
  late final PartySocket socket;

  FakeChannel get channel => channels.last;
}

/// One answer of [FakeServer].
class Reply {
  final int status;
  final Object? body;

  /// The request never gets an answer.
  final bool offline;

  const Reply(this.status, [this.body]) : offline = false;
  const Reply.offline() : status = 0, body = null, offline = true;

  Reply.data(Map<String, dynamic> data) : this(200, {'data': data});

  Reply.error(int status, String code)
    : this(status, {
        'error': {'code': code, 'message': 'english text'},
      });
}

/// The REST side: what each `METHOD /path` answers. Unknown routes are a 404,
/// as on a server without rooms.
class FakeServer implements HttpClientAdapter {
  final routes = <String, Reply>{};
  final calls = <String>[];
  final bodies = <Object?>[];

  late final Dio dio = Dio(BaseOptions(baseUrl: 'http://server.test'))
    ..httpClientAdapter = this;

  late final PartyRepository repo = PartyRepository(dio: dio);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = '${options.method} ${options.path}';
    calls.add(key);
    bodies.add(options.data);
    final reply = routes[key] ?? const Reply(404, '404 page not found');
    if (reply.offline) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    final json = reply.body is! String;
    return ResponseBody.fromString(
      json ? jsonEncode(reply.body) : reply.body! as String,
      reply.status,
      headers: {
        Headers.contentTypeHeader: [json ? 'application/json' : 'text/plain'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

// ── REST payloads ───────────────────────────────────────────────────────────

const configRoute = 'GET /api/v1/rooms/config';
const listRoute = 'GET /api/v1/rooms';
const mineRoute = 'GET /api/v1/rooms/mine';
const createRoute = 'POST /api/v1/rooms';
const quickJoinRoute = 'POST /api/v1/rooms/quick-join';
const joinCodeRoute = 'POST /api/v1/rooms/join';

Map<String, dynamic> configJson({bool enabled = true, bool bots = true}) => {
  'enabled': enabled,
  if (bots) 'bot_levels': ['easy', 'medium', 'hard'],
  'seats': {'min': 3, 'max': 6, 'step': 1, 'default': 4},
  'default_mode': 'race',
  'fee_options': [0, 20, 50, 100],
  'default_fee': 20,
  'turn_sec': {'min': 8, 'max': 20, 'step': 1, 'default': 12},
  'drop_ms_options': [0, 500, 1000, 1500, 2000],
  'default_drop_ms': 0,
  'floor_sec': {'min': 3, 'max': 8, 'step': 1, 'default': 5},
  'target': {'min': 40, 'max': 120, 'step': 10, 'default': 60},
  'rule_letters': [
    'ا', 'ب', 'ت', 'د', 'ر', 'ز', 'س', 'ش', 'ع', 'ف', 'ق', 'ک', 'ل', 'م', 'ن', //
    'و', 'ه',
  ],
  'rules': {
    'reverse': {'letter': 'ق', 'on': true},
    'skip': {'letter': 'ش', 'on': true},
    'choose': {'letter': 'ک', 'on': true},
    'plus': {'letter': 'ف', 'on': false},
  },
  'prize_split': [70, 30],
  'choose_sec': 5,
  'timeout_penalty': 5,
  'plus_penalty': 5,
  'plus_min_letters': 5,
  'reconnect_sec': 30,
};

Map<String, dynamic> refJson(String roomId, {String status = 'waiting'}) => {
  'room_id': roomId,
  'code': 'K7PM2Q',
  'status': status,
};

Map<String, dynamic> summaryJson(String roomId, {int taken = 2}) => {
  'room_id': roomId,
  'mode': 'elimination',
  'taken': taken,
  'seats': 4,
  'fee': 20,
  'turn_sec': 12,
  'drop_ms': 1000,
  'floor_sec': 5,
  'target': 60,
  'rules': {'skip': 'ش', 'reverse': 'ق'},
  'host_name': 'سارا',
};

// ── Socket payloads ─────────────────────────────────────────────────────────

/// A seat of a snapshot; [count] is left out in elimination.
Map<String, dynamic> seatJson(
  String id, {
  int seat = 0,
  int? count = 60,
  String? out,
  String? bot,
}) => {
  'player_id': id,
  'username': 'نام $id',
  'seat': seat,
  'connected': true,
  if (count != null) 'count': count,
  if (out != null) 'out': out,
  if (bot != null) 'bot': bot,
};

Map<String, dynamic> botJson(int n, {int seat = 0, int? count = 60}) =>
    seatJson('bot:$n', seat: seat, count: count, bot: 'easy');

Map<String, dynamic> settingsJson({
  String mode = 'race',
  int fee = 20,
  int dropMs = 1000,
}) => {
  'mode': mode,
  'seats': 4,
  'fee': fee,
  'turn_sec': 12,
  'drop_ms': dropMs,
  'floor_sec': 5,
  'target': 60,
  'rules': {'reverse': 'ق', 'skip': 'ش', 'choose': 'ک'},
};

/// Turn order a, me, b: the local player is in the middle, so the views have to
/// rotate.
List<Map<String, dynamic>> threeSeats({String mode = 'race'}) => [
  for (final (i, id) in ['a', 'me', 'b'].indexed)
    seatJson(id, seat: i, count: mode == 'race' ? 60 : null),
];

Map<String, dynamic> gameJson({
  String current = 'me',
  String direction = 'cw',
  int round = 1,
  int turnMs = 12000,
  int deadlineMs = 12000,
  bool choosing = false,
  List<Map<String, String>> chain = const [],
  List<Map<String, dynamic>>? places,
}) => {
  'direction': direction,
  if (current.isNotEmpty) 'current_player': current,
  'round': round,
  'turn_ms': turnMs,
  'deadline_ms': deadlineMs,
  if (choosing) 'choosing': true,
  'chain': chain,
  if (places != null) 'places': places,
};

Map<String, dynamic> snapshotJson({
  String status = 'waiting',
  String mode = 'race',
  String visibility = 'private',
  String hostId = 'a',
  List<Map<String, dynamic>>? players,
  Map<String, dynamic>? game,
  int? startInMs,
  int pot = 60,
}) => {
  'room_id': 'r1',
  'code': 'K7PM2Q',
  'status': status,
  'visibility': visibility,
  'host_id': hostId,
  'settings': settingsJson(mode: mode),
  'players': players ?? threeSeats(mode: mode),
  'pot': pot,
  if (startInMs != null) 'start_in_ms': startInMs,
  if (game != null) 'game': game,
};

Map<String, dynamic> roomState(Map<String, dynamic> state) => {
  'type': 'room_state',
  'state': state,
};

Map<String, dynamic> gameStart({String mode = 'race', String current = 'me'}) =>
    {
      'type': 'game_start',
      'state': snapshotJson(
        status: 'active',
        mode: mode,
        game: gameJson(current: current),
      ),
    };

Map<String, dynamic> turn(
  String playerId, {
  int ms = 12000,
  int round = 1,
  String? nextLetter,
  int minLetters = 0,
}) => {
  'type': 'turn',
  'player_id': playerId,
  'deadline_ms': ms,
  'round': round,
  if (nextLetter != null) 'next_letter': nextLetter,
  if (minLetters > 0) 'min_letters': minLetters,
};

Map<String, dynamic> accepted(String playerId, String word, {int? count}) => {
  'type': 'word_accepted',
  'player_id': playerId,
  'word': word,
  'letters': word.length,
  if (count != null) 'count': count,
};

Map<String, dynamic> ruleFired(
  String rule, {
  String by = 'a',
  String target = 'me',
  String direction = 'cw',
  int? penalty,
  int? count,
  int? minLetters,
}) => {
  'type': 'rule_fired',
  'rule': rule,
  'by': by,
  'target': target,
  'direction': direction,
  if (penalty != null) 'penalty': penalty,
  if (count != null) 'count': count,
  if (minLetters != null) 'min_letters': minLetters,
};

Map<String, dynamic> playerOut(String playerId, String reason) => {
  'type': 'player_out',
  'player_id': playerId,
  'reason': reason,
};

Map<String, dynamic> gameOver(
  List<(String, int, int)> places, {
  List<(String, String)> chain = const [],
}) => {
  'type': 'game_over',
  'places': [
    for (final (id, place, payout) in places)
      {'player_id': id, 'place': place, 'payout': payout},
  ],
  // Go leaves an empty chain out.
  if (chain.isNotEmpty)
    'chain': [
      for (final (id, word) in chain) {'player_id': id, 'word': word},
    ],
};
