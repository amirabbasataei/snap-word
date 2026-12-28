import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/party/cubit/party_create_cubit.dart';
import 'package:wordchain/features/party/cubit/party_list_cubit.dart';
import 'package:wordchain/features/party/cubit/party_room_cubit.dart';
import 'package:wordchain/features/party/data/party_config.dart';
import 'package:wordchain/features/party/data/party_invites.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';

import 'party_data_support.dart';

class _UserSocket extends Fake implements UserSocketService {
  final _events = StreamController<WebSocketEvent>.broadcast();
  final _connected = StreamController<void>.broadcast();

  @override
  Stream<WebSocketEvent> get events => _events.stream;
  @override
  Stream<void> get connected => _connected.stream;

  void says(String type, [Map<String, dynamic> data = const {}]) =>
      _events.add(WebSocketEvent(type, {'type': type, ...data}));
  void reconnects() => _connected.add(null);
}

/// The REST routes' error codes (`handler/party.go` and its middleware).
const _restCodes = {
  'rooms_disabled': 403,
  'invalid_room_settings': 400,
  'room_not_found': 404,
  'room_full': 409,
  'room_started': 409,
  'already_in_room': 409,
  'no_open_room': 404,
  'not_room_host': 403,
  'insufficient_coins': 402,
  'invalid_body': 400,
  'internal_error': 500,
};

void main() {
  late FakeServer server;

  setUp(() {
    server = FakeServer();
    server.routes[configRoute] = Reply.data(configJson());
    server.routes[listRoute] = Reply.data({
      'rooms': [summaryJson('r1')],
    });
    server.routes[mineRoute] = Reply.data({'room': null});
  });

  group('repository', () {
    test('config is the server\'s', () async {
      final config = await server.repo.config();
      expect(config.enabled, isTrue);
      expect(config.target.step, 10);
      expect(config.defaultSettings, const PartySettings());
      expect(server.repo.lastConfig, config);
      expect(config.botLevels, ['easy', 'medium', 'hard']);

      // A server from before the bots.
      server.routes[configRoute] = Reply.data(configJson(bots: false));
      expect((await server.repo.config()).botLevels, isEmpty);
    });

    test('a list row', () async {
      final list = await server.repo.list();
      expect(list.rooms.single, const PartyRoomSummary(
        id: 'r1',
        mode: PartyMode.elimination,
        taken: 2,
        seats: 4,
        fee: 20,
        turnSeconds: 12,
        rules: [
          PartyRule(PartyRuleKind.reverse, 'ق'),
          PartyRule(PartyRuleKind.skip, 'ش'),
        ],
      ));
    });

    for (final MapEntry(key: code, value: status) in _restCodes.entries) {
      test('$code becomes its Persian text', () async {
        server.routes[quickJoinRoute] = Reply.error(status, code);
        expect(translatedErrorCodes, contains(code));
        await expectLater(
          server.repo.quickJoin(),
          throwsA(
            isA<PartyException>()
                .having((e) => e.code, 'code', code)
                .having((e) => e.message, 'message', errorMessageFor(code)),
          ),
        );
      });
    }

    test('offline is the network message', () async {
      server.routes[quickJoinRoute] = const Reply.offline();
      await expectLater(
        server.repo.quickJoin(),
        throwsA(
          isA<PartyException>().having(
            (e) => e.message,
            'message',
            networkErrorMessage,
          ),
        ),
      );
    });

    test('create sends every setting, and no rules as {}', () async {
      server.routes[createRoute] = Reply.data(refJson('r9'));
      await server.repo.create(
        const PartySettings(private: true, dropSeconds: 1.5, enabled: {}),
      );
      expect(server.bodies.single, {
        'mode': 'race',
        'visibility': 'private',
        'seats': 4,
        'fee': 20,
        'turn_sec': 12,
        'drop_ms': 1500,
        'floor_sec': 5,
        'target': 60,
        'rules': <String, String>{},
      });
    });

    test('join, join by code and invite', () async {
      server.routes['POST /api/v1/rooms/r1/join'] = Reply.data(refJson('r1'));
      server.routes[joinCodeRoute] = Reply.data(refJson('r2'));
      server.routes['POST /api/v1/rooms/r1/invite'] = Reply.data({
        'invited': ['f1'],
      });
      expect((await server.repo.join('r1')).roomId, 'r1');
      expect((await server.repo.joinByCode('K7PM2Q')).roomId, 'r2');
      expect(server.bodies.last, {'code': 'K7PM2Q'});
      expect(await server.repo.invite('r1', ['f1', 'f2']), ['f1']);
      expect(server.bodies.last, {
        'user_ids': ['f1', 'f2'],
      });
    });
  });

  group('list', () {
    var signedIn = true;
    late _UserSocket socket;

    PartyListCubit make() {
      socket = _UserSocket();
      return PartyListCubit(
        repository: server.repo,
        isSignedIn: () => signedIn,
        userSocket: socket,
      );
    }

    setUp(() => signedIn = true);

    test('loads config and rooms', () async {
      final cubit = make();
      await cubit.load();
      expect(cubit.state.status, PartyListStatus.loaded);
      expect(cubit.state.rooms.single.id, 'r1');
      expect(cubit.state.myRoom, isNull);
    });

    test('a guest is not asked for their room', () async {
      signedIn = false;
      final cubit = make();
      await cubit.load();
      expect(server.calls, isNot(contains(mineRoute)));
      expect(cubit.state.status, PartyListStatus.loaded);
    });

    for (final (name, reply) in [
      ('a server without rooms (404)', const Reply(404, '404 page not found')),
      ('no network', const Reply.offline()),
      ('a server error', Reply.error(500, 'internal_error')),
      ('a page that is not JSON', const Reply(200, '<html></html>')),
      ('enabled: false', Reply.data(configJson(enabled: false))),
    ]) {
      test('config, $name: closed, with no message', () async {
        server.routes[configRoute] = reply;
        final cubit = make();
        await cubit.load();
        expect(cubit.state.status, PartyListStatus.closed);
        expect(cubit.state.errorMessage, isNull);
        expect(server.calls, isNot(contains(listRoute)));
      });
    }

    test('rooms_disabled from the list: closed', () async {
      server.routes[listRoute] = Reply.error(403, 'rooms_disabled');
      final cubit = make();
      await cubit.load();
      expect(cubit.state.status, PartyListStatus.closed);
    });

    test('a list that fails to load', () async {
      server.routes[listRoute] = const Reply.offline();
      final cubit = make();
      await cubit.load();
      expect(cubit.state.status, PartyListStatus.failed);
      expect(cubit.state.errorMessage, networkErrorMessage);
    });

    test('a silent reload that fails keeps the list', () async {
      final cubit = make();
      await cubit.load();
      server.routes[configRoute] = const Reply.offline();
      await cubit.load(silent: true);
      expect(cubit.state.status, PartyListStatus.loaded);

      server.routes[configRoute] = Reply.data(configJson());
      server.routes[listRoute] = const Reply.offline();
      await cubit.load(silent: true);
      expect(cubit.state.status, PartyListStatus.loaded);
      expect(cubit.state.rooms, hasLength(1));
    });

    test('a running game is offered, even with rooms closed', () async {
      server.routes[configRoute] = Reply.data(configJson(enabled: false));
      server.routes[mineRoute] = Reply.data({
        'room': refJson('r7', status: 'active'),
      });
      final cubit = make();
      await cubit.load();
      expect(cubit.state.status, PartyListStatus.closed);
      expect(cubit.state.myRoom!.roomId, 'r7');
      expect(cubit.state.myRoom!.status, PartyStatus.active);
    });

    test('rooms_changed reloads the list only', () async {
      final cubit = make();
      await cubit.load();
      server.calls.clear();
      server.routes[listRoute] = Reply.data({
        'rooms': [summaryJson('r1'), summaryJson('r2')],
      });
      socket.says('rooms_changed');
      await pumpEventQueue();
      expect(cubit.state.rooms, hasLength(2));
      expect(server.calls, [listRoute]);

      socket.says('inbox_changed');
      await pumpEventQueue();
      expect(server.calls, hasLength(1));
    });

    test('a socket reconnect reloads everything', () async {
      final cubit = make();
      await cubit.load();
      server.calls.clear();
      socket.reconnects();
      await pumpEventQueue();
      expect(server.calls, containsAll([configRoute, mineRoute, listRoute]));
    });

    test('rooms_changed while closed asks for the config again', () async {
      server.routes[configRoute] = Reply.data(configJson(enabled: false));
      final cubit = make();
      await cubit.load();
      server.routes[configRoute] = Reply.data(configJson());
      socket.says('rooms_changed');
      await pumpEventQueue();
      expect(cubit.state.status, PartyListStatus.loaded);
    });

    test('a join answers the room', () async {
      server.routes[quickJoinRoute] = Reply.data(refJson('r1'));
      final cubit = make();
      await cubit.load();
      final room = await cubit.quickJoin();
      expect(room!.roomId, 'r1');
      expect(cubit.state.myRoom, room);
      expect(cubit.state.joining, isFalse);
    });

    test('a full room: the reason stays over the reload', () async {
      server.routes[joinCodeRoute] = Reply.error(409, 'room_full');
      final cubit = make();
      await cubit.load();
      server.calls.clear();
      expect(await cubit.joinByCode('K7PM2Q'), isNull);
      expect(cubit.state.errorMessage, errorMessageFor('room_full'));
      expect(cubit.state.joining, isFalse);
      expect(server.calls, contains(listRoute));
    });

    test('already_in_room brings the player\'s room', () async {
      server.routes[quickJoinRoute] = Reply.error(409, 'already_in_room');
      final cubit = make();
      await cubit.load();
      server.routes[mineRoute] = Reply.data({'room': refJson('r5')});
      await cubit.quickJoin();
      expect(cubit.state.myRoom!.roomId, 'r5');
      expect(cubit.state.errorCode, 'already_in_room');
    });

    test('rooms_disabled on a join closes the tab', () async {
      server.routes[quickJoinRoute] = Reply.error(403, 'rooms_disabled');
      final cubit = make();
      await cubit.load();
      await cubit.quickJoin();
      expect(cubit.state.status, PartyListStatus.closed);
      expect(cubit.state.errorCode, 'rooms_disabled');
    });
  });

  group('create', () {
    test('starts from the server\'s defaults and keeps inside them', () {
      final cubit = PartyCreateCubit(
        repository: server.repo,
        config: PartyConfig.fromJson(configJson()),
      );
      expect(cubit.state.settings, const PartySettings());
      cubit.edit(
        const PartySettings(
          seats: 9,
          fee: 33,
          turnSeconds: 2,
          dropSeconds: .7,
          floorSeconds: 20,
          target: 76,
          letters: {PartyRuleKind.reverse: 'ق', PartyRuleKind.skip: 'ق'},
          enabled: {PartyRuleKind.reverse, PartyRuleKind.skip},
        ),
      );
      final s = cubit.state.settings;
      expect(s.seats, 6);
      expect(s.fee, 20);
      expect(s.turnSeconds, 8);
      expect(s.dropSeconds, 0);
      expect(s.floorSeconds, 8);
      expect(s.target, 80);
      // The clashing rule moves to the first free letter of the pool.
      expect(s.letters[PartyRuleKind.skip], 'ا');
    });

    test('answers the new room', () async {
      server.routes[createRoute] = Reply.data(refJson('r9'));
      final cubit = PartyCreateCubit(repository: server.repo);
      final room = await cubit.create(const PartySettings(private: true));
      expect(room!.roomId, 'r9');
      expect(cubit.state.room, room);
      expect(cubit.state.submitting, isFalse);
    });

    test('says why it could not', () async {
      server.routes[createRoute] = Reply.error(402, 'insufficient_coins');
      final cubit = PartyCreateCubit(repository: server.repo);
      expect(await cubit.create(), isNull);
      expect(cubit.state.errorCode, 'insufficient_coins');
      expect(cubit.state.errorMessage, errorMessageFor('insufficient_coins'));
    });
  });

  group('waiting room', () {
    late FakeRoomSocket room;
    late PartyRoomCubit cubit;

    setUp(() async {
      room = FakeRoomSocket();
      cubit = PartyRoomCubit(
        repository: server.repo,
        socket: room.socket,
        roomId: 'r1',
        myId: 'me',
      )..enter();
      await pumpEventQueue();
      room.channel.open();
      await pumpEventQueue();
    });

    tearDown(() async {
      await cubit.close();
      room.socket.dispose();
    });

    Future<PartyRoomState> says(Map<String, dynamic> message) async {
      room.channel.says(message);
      await pumpEventQueue();
      return cubit.state;
    }

    test('room_state: the seats, local player first', () async {
      final state = await says(roomState(snapshotJson()));
      final view = state.view!;
      expect(state.phase, PartyRoomPhase.waiting);
      expect(view.players.map((p) => p.id), ['me', 'b', 'a']);
      expect(view.hostId, 'a');
      expect(view.isHost, isFalse);
      expect(view.code, 'K7PM2Q');
      expect(view.startsIn, isNull);
    });

    test('bots: marked, not counted as people, added and removed', () async {
      final state = await says(
        roomState(
          snapshotJson(
            hostId: 'me',
            players: [
              seatJson('me'),
              botJson(1, seat: 1),
              botJson(2, seat: 2),
            ],
          ),
        ),
      );
      final view = state.view!;
      expect(view.players.map((p) => p.bot), [false, true, true]);
      expect(view.bots, 2);
      expect(view.canStart, isTrue);
      expect(view.hasFreeSeat, isTrue);
      expect(view.feeNow, 0, reason: 'alone with bots plays for nothing');

      cubit.addBots('hard');
      expect(room.channel.moves.last, {'type': 'add_bots', 'level': 'hard'});
      cubit.removeBot('bot:1');
      expect(room.channel.moves.last, {
        'type': 'remove_bot',
        'player_id': 'bot:1',
      });
    });

    test('a public room shows no code', () async {
      final state = await says(
        roomState(snapshotJson(visibility: 'public')),
      );
      expect(state.view!.code, isNull);
    });

    test('start, leave and invite', () async {
      await says(roomState(snapshotJson()));
      cubit.start();
      expect(room.channel.moves.last, {'type': 'start'});

      server.routes['POST /api/v1/rooms/r1/invite'] = Reply.data({
        'invited': ['f1'],
      });
      await cubit.invite(['f1']);
      expect(cubit.state.invited, {'f1'});

      cubit.leave();
      expect(room.channel.moves.last, {'type': 'leave'});
      expect(cubit.state.phase, PartyRoomPhase.left);
      expect(room.socket.link, PartyLink.idle);
    });

    test('an invite that fails says why', () async {
      server.routes['POST /api/v1/rooms/r1/invite'] = Reply.error(
        403,
        'not_room_host',
      );
      await cubit.invite(['f1']);
      expect(cubit.state.errorMessage, errorMessageFor('not_room_host'));
    });

    test('game_start: started, and the socket stays for the game', () async {
      final state = await says(gameStart());
      expect(state.phase, PartyRoomPhase.started);
      await cubit.close();
      expect(room.socket.link, PartyLink.open);
    });

    test('room_state of a running game (resume): started', () async {
      final state = await says(
        roomState(snapshotJson(status: 'active', game: gameJson())),
      );
      expect(state.phase, PartyRoomPhase.started);
    });

    test('room_closed', () async {
      final state = await says({
        'type': 'room_closed',
        'reason': 'wait_timeout',
      });
      expect(state.phase, PartyRoomPhase.closed);
      expect(state.closedReason, 'wait_timeout');
    });

    for (final code in ['insufficient_coins', 'already_in_room']) {
      test('error $code loses the seat', () async {
        await says(roomState(snapshotJson()));
        final state = await says({'type': 'error', 'code': code});
        expect(state.phase, PartyRoomPhase.closed);
        expect(state.closedReason, code);
        expect(state.errorMessage, errorMessageFor(code));
        expect(room.socket.link, isNot(PartyLink.reconnecting));
      });
    }

    for (final code in [
      'not_enough_players',
      'players_not_ready',
      'not_room_host',
      'internal_error',
    ]) {
      test('error $code keeps the seat', () async {
        await says(roomState(snapshotJson()));
        final state = await says({'type': 'error', 'code': code});
        expect(state.phase, PartyRoomPhase.waiting);
        expect(state.errorMessage, errorMessageFor(code));
      });
    }

    test('closing while waiting keeps the seat connected', () async {
      await says(roomState(snapshotJson()));
      await cubit.close();
      expect(room.socket.link, PartyLink.open);
      expect(room.channel.moves, isEmpty);
    });

    test('closing after the room closed drops the connection', () async {
      await says({'type': 'room_closed', 'reason': 'wait_timeout'});
      await cubit.close();
      expect(room.socket.link, PartyLink.idle);
    });
  });

  test('the full room counts down, one a second', () {
    fakeAsync((async) {
      final room = FakeRoomSocket();
      final cubit = PartyRoomCubit(
        repository: server.repo,
        socket: room.socket,
        roomId: 'r1',
        myId: 'me',
      )..enter();
      async.flushMicrotasks();
      room.channel.open();
      room.channel.says(roomState(snapshotJson(startInMs: 3000)));
      async.flushMicrotasks();
      expect(cubit.state.startsIn, 3);
      async.elapse(const Duration(seconds: 1));
      expect(cubit.state.startsIn, 2);
      async.elapse(const Duration(seconds: 4));
      expect(cubit.state.startsIn, 1);

      // Somebody left: no countdown.
      room.channel.says(roomState(snapshotJson()));
      async.flushMicrotasks();
      expect(cubit.state.startsIn, isNull);
      cubit.close();
      room.socket.dispose();
      async.flushMicrotasks();
    });
  });

  test('room_invite is a stream of invitations', () async {
    final socket = _UserSocket();
    final heard = <PartyInvite>[];
    final sub = socket.roomInvites.listen(heard.add);
    socket.says('rooms_changed');
    socket.says('room_invite', {'room_id': 'r1'});
    socket.says('room_invite', {
      'room_id': 'r1',
      'code': 'K7PM2Q',
      'host_username': 'سارا',
      'mode': 'race',
      'fee': 20,
    });
    await pumpEventQueue();
    expect(heard, const [
      PartyInvite(
        roomId: 'r1',
        code: 'K7PM2Q',
        hostName: 'سارا',
        mode: PartyMode.race,
        fee: 20,
      ),
    ]);
    await sub.cancel();
  });
}
