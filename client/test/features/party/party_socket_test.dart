import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/party/cubit/party_game_bloc.dart';
import 'package:wordchain/features/party/cubit/party_room_cubit.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_socket.dart';

import 'party_data_support.dart';

/// The room socket: reconnect within the grace, resume, replay.
void main() {
  group('reconnect', () {
    late FakeRoomSocket room;
    late PartySocket socket;

    /// Connects and opens, inside [async].
    void open(FakeAsync async) {
      room = FakeRoomSocket();
      socket = room.socket;
      socket.connect('r1');
      async.flushMicrotasks();
      room.channel.open();
      async.flushMicrotasks();
    }

    void drop(FakeAsync async) {
      room.channel.serverCloses();
      async.flushMicrotasks();
    }

    test('retries after 1, 2, 4, 8, 8 s and gives up at 30', () {
      fakeAsync((async) {
        open(async);
        drop(async);
        expect(socket.link, PartyLink.reconnecting);

        for (final (i, wait) in [1, 2, 4, 8, 8].indexed) {
          async.elapse(Duration(seconds: wait, milliseconds: -1));
          expect(room.channels, hasLength(i + 1), reason: 'before try $i');
          async.elapse(const Duration(milliseconds: 1));
          expect(room.channels, hasLength(i + 2), reason: 'try $i');
          room.channel.failHandshake();
          async.flushMicrotasks();
        }
        // 23 s gone; the next try would be at 31.
        async.elapse(const Duration(seconds: 6));
        expect(socket.link, PartyLink.reconnecting);
        async.elapse(const Duration(seconds: 1));
        expect(socket.link, PartyLink.lost);
        async.elapse(const Duration(minutes: 5));
        expect(room.channels, hasLength(6), reason: 'no more tries');

        socket.retry();
        async.flushMicrotasks();
        expect(room.channels, hasLength(7));
        room.channel.open();
        async.flushMicrotasks();
        expect(socket.link, PartyLink.open);
        socket.dispose();
      });
    });

    test('a later loss starts the backoff and the grace again', () {
      fakeAsync((async) {
        open(async);
        drop(async);
        async.elapse(const Duration(seconds: 1));
        room.channel.open();
        async.flushMicrotasks();
        expect(socket.link, PartyLink.open);

        drop(async);
        async.elapse(const Duration(seconds: 1));
        expect(room.channels, hasLength(3));
        socket.dispose();
      });
    });

    test('a silent connection is given up and reopened', () {
      fakeAsync((async) {
        open(async);
        async.elapse(const Duration(seconds: 10));
        expect(room.channel.sent, [
          {'type': 'ping'},
          {'type': 'ping'},
        ]);
        async.elapse(const Duration(seconds: 5));
        expect(socket.link, PartyLink.reconnecting);
        async.elapse(const Duration(seconds: 1));
        expect(room.channels, hasLength(2));
        socket.dispose();
      });
    });

    test('a handshake that hangs is retried', () {
      fakeAsync((async) {
        final hung = FakeRoomSocket();
        hung.socket.connect('r1');
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 9));
        expect(hung.channels, hasLength(2));
        hung.socket.dispose();
      });
    });

    test('expectClose stops it', () {
      fakeAsync((async) {
        open(async);
        drop(async);
        socket.expectClose();
        expect(socket.link, PartyLink.ended);
        async.elapse(const Duration(minutes: 1));
        expect(room.channels, hasLength(1));
        socket.dispose();
      });
    });

    test('replaced by another device: it stops and stays stopped', () {
      fakeAsync((async) {
        final r = FakeRoomSocket();
        final bloc = PartyGameBloc(
          repository: FakeServer().repo,
          socket: r.socket,
          roomId: 'r1',
          myId: 'me',
        )..add(const PartyGameOpened());
        async.flushMicrotasks();
        r.channel.open();
        r.channel.says(gameStart());
        async.flushMicrotasks();

        r.channel.says({'type': 'error', 'code': 'replaced'});
        r.channel.serverCloses();
        async.elapse(const Duration(minutes: 1));
        expect(r.socket.link, PartyLink.ended);
        expect(r.channels, hasLength(1));
        expect(bloc.state.phase, PartyGamePhase.closed);
        expect(bloc.state.closedReason, partyReplaced);
        bloc.close();
        r.socket.dispose();
        async.flushMicrotasks();
      });
    });

    test('replaced in the waiting room closes it', () {
      fakeAsync((async) {
        final r = FakeRoomSocket();
        final waiting = PartyRoomCubit(
          repository: FakeServer().repo,
          socket: r.socket,
          roomId: 'r1',
          myId: 'me',
        )..enter();
        async.flushMicrotasks();
        r.channel.open();
        r.channel.says(roomState(snapshotJson()));
        r.channel.says({'type': 'error', 'code': 'replaced'});
        async.elapse(const Duration(minutes: 1));
        expect(waiting.state.phase, PartyRoomPhase.closed);
        expect(waiting.state.closedReason, partyReplaced);
        expect(r.channels, hasLength(1));
        waiting.close();
        r.socket.dispose();
        async.flushMicrotasks();
      });
    });

    test('nothing is sent while the connection is down', () {
      fakeAsync((async) {
        open(async);
        drop(async);
        expect(socket.submitWord('کتاب'), isFalse);
        expect(socket.start(), isFalse);
        socket.dispose();
      });
    });

    test('the game resumes from the room_state of the new connection', () {
      fakeAsync((async) {
        final r = FakeRoomSocket();
        final server = FakeServer();
        final bloc = PartyGameBloc(
          repository: server.repo,
          socket: r.socket,
          roomId: 'r1',
          myId: 'me',
        )..add(const PartyGameOpened());
        async.flushMicrotasks();
        r.channel.open();
        r.channel.says(gameStart());
        async.flushMicrotasks();

        r.channel.serverCloses();
        async.flushMicrotasks();
        expect(bloc.state.link, PartyLink.reconnecting);
        expect(bloc.state.phase, PartyGamePhase.playing);

        async.elapse(const Duration(seconds: 1));
        r.channel.open();
        r.channel.says(
          roomState(
            snapshotJson(
              status: 'active',
              game: gameJson(
                current: 'b',
                deadlineMs: 3000,
                chain: [
                  {'player_id': 'a', 'word': 'کتاب'},
                ],
              ),
            ),
          ),
        );
        async.flushMicrotasks();
        expect(bloc.state.link, PartyLink.open);
        expect(bloc.state.currentId, 'b');
        expect(bloc.state.table!.words, ['کتاب']);
        bloc.close();
        r.socket.dispose();
        async.flushMicrotasks();
      });
    });

    test('lost and the room gone (a server restart): closed', () {
      fakeAsync((async) {
        final r = FakeRoomSocket();
        final server = FakeServer();
        server.routes[mineRoute] = Reply.data({'room': null});
        final bloc = PartyGameBloc(
          repository: server.repo,
          socket: r.socket,
          roomId: 'r1',
          myId: 'me',
        )..add(const PartyGameOpened());
        async.flushMicrotasks();
        r.channel.open();
        r.channel.says(gameStart());
        async.flushMicrotasks();
        r.channel.serverCloses();
        async.elapse(const Duration(seconds: 31));
        expect(bloc.state.link, PartyLink.lost);
        expect(bloc.state.phase, PartyGamePhase.closed);
        expect(bloc.state.closedReason, partyRoomGone);
        bloc.close();
        r.socket.dispose();
        async.flushMicrotasks();
      });
    });

    test('lost while offline: the game stays, to reconnect', () {
      fakeAsync((async) {
        final r = FakeRoomSocket();
        final server = FakeServer();
        server.routes[mineRoute] = const Reply.offline();
        final bloc = PartyGameBloc(
          repository: server.repo,
          socket: r.socket,
          roomId: 'r1',
          myId: 'me',
        )..add(const PartyGameOpened());
        async.flushMicrotasks();
        r.channel.open();
        r.channel.says(gameStart());
        async.flushMicrotasks();
        r.channel.serverCloses();
        async.elapse(const Duration(seconds: 31));
        expect(bloc.state.link, PartyLink.lost);
        expect(bloc.state.phase, PartyGamePhase.playing);

        final before = r.channels.length;
        bloc.add(const PartyReconnectRequested());
        async.flushMicrotasks();
        expect(r.channels, hasLength(before + 1));
        bloc.close();
        r.socket.dispose();
        async.flushMicrotasks();
      });
    });
  });

  group('replay', () {
    test('a late listener gets the snapshot and what followed', () async {
      final room = FakeRoomSocket();
      room.socket.connect('r1');
      await pumpEventQueue();
      room.channel.open();
      room.channel.says(roomState(snapshotJson()));
      room.channel.says(gameStart());
      room.channel.says(turn('me'));
      room.channel.says({
        'type': 'timer_update',
        'player_id': 'me',
        'remaining_ms': 9000,
      });
      room.channel.says({'type': 'error', 'code': 'internal_error'});
      room.channel.says({
        'type': 'timer_update',
        'player_id': 'me',
        'remaining_ms': 8500,
      });
      room.channel.says(accepted('me', 'کتاب', count: 56));
      await pumpEventQueue();

      final heard = <PartyServerEvent>[];
      final sub = room.socket.events.listen(heard.add);
      await pumpEventQueue();
      expect(heard.map((e) => e.runtimeType), [
        PartyGameStartEvent,
        PartyTurnEvent,
        PartyTimerEvent,
        PartyWordAcceptedEvent,
      ]);
      await sub.cancel();
      room.socket.dispose();
    });

    test('the game bloc takes over from the waiting room', () async {
      final room = FakeRoomSocket();
      final server = FakeServer();
      final waiting = PartyRoomCubit(
        repository: server.repo,
        socket: room.socket,
        roomId: 'r1',
        myId: 'me',
      )..enter();
      await pumpEventQueue();
      room.channel.open();
      room.channel.says(gameStart());
      room.channel.says(turn('me'));
      room.channel.says(accepted('me', 'کتاب', count: 56));
      await pumpEventQueue();
      expect(waiting.state.phase, PartyRoomPhase.started);
      await waiting.close();

      final bloc = PartyGameBloc(
        repository: server.repo,
        socket: room.socket,
        roomId: 'r1',
        myId: 'me',
      )..add(const PartyGameOpened());
      await pumpEventQueue();
      expect(room.channels, hasLength(1));
      expect(bloc.state.phase, PartyGamePhase.playing);
      expect(bloc.state.table!.words, ['کتاب']);
      await bloc.close();
      room.socket.dispose();
    });
  });
}
