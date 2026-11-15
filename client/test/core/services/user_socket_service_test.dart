import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';

/// A scriptable channel: the test plays the server side.
class _FakeChannel extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  _FakeChannel(this.uri);

  final Uri uri;
  final _incoming = StreamController<dynamic>();
  final _ready = Completer<void>();
  final sent = <String>[];
  bool sinkClosed = false;

  void open() => _ready.complete();
  void failHandshake() {
    _ready.completeError(Exception('401'));
    _incoming.close();
  }

  void serverSends(Map<String, dynamic> m) => _incoming.add(jsonEncode(m));
  void serverCloses() => _incoming.close();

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
  final _FakeChannel c;
  @override
  void add(dynamic data) => c.sent.add(data as String);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<_FakeChannel> channels;
  late String? token;
  late UserSocketService service;
  late int tokenCalls;

  UserSocketService make() {
    channels = [];
    tokenCalls = 0;
    token = 'tok';
    return UserSocketService(
      wsBaseUrl: () => 'wss://example.test',
      tokenProvider: () async {
        tokenCalls++;
        return token;
      },
      socket: WebSocketService(
        channelFactory: (uri) {
          final ch = _FakeChannel(uri);
          channels.add(ch);
          return ch;
        },
      ),
    );
  }

  test('connects only while signed in, with the token in the URL', () {
    fakeAsync((async) {
      service = make()..start();
      async.flushMicrotasks();
      expect(channels, isEmpty);

      service.setSignedIn(true);
      async.flushMicrotasks();
      expect(channels, hasLength(1));
      expect(
        channels.single.uri.toString(),
        'wss://example.test/api/v1/ws/user?token=tok',
      );

      service.setSignedIn(false);
      async.flushMicrotasks();
      expect(channels.single.sinkClosed, isTrue);
      async.elapse(const Duration(minutes: 5));
      expect(channels, hasLength(1), reason: 'signed out: never reconnects');
      service.dispose();
    });
  });

  test('announces each open and surfaces server events', () {
    fakeAsync((async) {
      service = make()..start();
      service.setSignedIn(true);
      async.flushMicrotasks();

      var opens = 0;
      final types = <String>[];
      service.connected.listen((_) => opens++);
      service.events.listen((e) => types.add(e.type));

      channels.single.open();
      async.flushMicrotasks();
      expect(opens, 1);
      expect(service.isOpen, isTrue);

      channels.single.serverSends({
        'type': 'challenge_accepted',
        'room_id': 'r',
      });
      channels.single.serverSends({'type': 'pong'});
      async.flushMicrotasks();
      expect(types, ['challenge_accepted'], reason: 'pong is internal');
      service.dispose();
    });
  });

  test('reconnects with growing backoff after a loss and re-announces', () {
    fakeAsync((async) {
      service = make()..start();
      service.setSignedIn(true);
      async.flushMicrotasks();
      var opens = 0;
      service.connected.listen((_) => opens++);

      channels[0].open();
      async.flushMicrotasks();
      channels[0].serverCloses();
      async.flushMicrotasks();
      expect(channels, hasLength(1));

      async.elapse(const Duration(milliseconds: 1100)); // 1 s backoff
      expect(channels, hasLength(2));
      channels[1].failHandshake(); // e.g. 401 on an expired token
      async.flushMicrotasks();

      async.elapse(const Duration(milliseconds: 1500));
      expect(channels, hasLength(2), reason: 'second wait is 2 s');
      async.elapse(const Duration(milliseconds: 700));
      expect(channels, hasLength(3));
      expect(tokenCalls, 3, reason: 'a fresh token is asked for every attempt');

      channels[2].open();
      async.flushMicrotasks();
      expect(opens, 2);
      service.dispose();
    });
  });

  test('pings while open and drops a connection that went silent', () {
    fakeAsync((async) {
      service = make()..start();
      service.setSignedIn(true);
      async.flushMicrotasks();
      channels[0].open();
      async.flushMicrotasks();

      async.elapse(const Duration(seconds: 26));
      expect(channels[0].sent, contains('{"type":"ping"}'));

      // No frame ever comes back: after three unanswered pings it reconnects.
      async.elapse(const Duration(seconds: 80));
      expect(channels[0].sinkClosed, isTrue);
      async.elapse(const Duration(seconds: 3));
      expect(channels.length, greaterThan(1));
      service.dispose();
    });
  });

  test('jwtSecondsLeft reads exp', () {
    String jwt(int exp) {
      String b(Object o) =>
          base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
      return '${b({'alg': 'HS256'})}.${b({'exp': exp})}.sig';
    }

    final now = DateTime.utc(2026, 1, 1);
    final sec = now.millisecondsSinceEpoch ~/ 1000;
    expect(jwtSecondsLeft(jwt(sec + 900), now: now), 900);
    expect(jwtSecondsLeft(jwt(sec - 5), now: now), -5);
    expect(jwtSecondsLeft('garbage'), isNull);
  });
}
