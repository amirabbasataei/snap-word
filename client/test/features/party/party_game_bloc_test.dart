import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/party/cubit/party_game_bloc.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_socket.dart';

import 'party_data_support.dart';

import '../../helpers/eitaa_build.dart';

/// Every server → client message of ROOMS_PLAN.md § 2.1 into the game bloc,
/// through the real socket and parser.
void main() {
  late FakeRoomSocket room;
  late FakeServer server;
  late PartyGameBloc bloc;

  setUp(() async {
    room = FakeRoomSocket();
    server = FakeServer();
    bloc = PartyGameBloc(
      repository: server.repo,
      socket: room.socket,
      roomId: 'r1',
      myId: 'me',
    )..add(const PartyGameOpened());
    await pumpEventQueue();
    room.channel.open();
    await pumpEventQueue();
  });

  tearDown(() async {
    await bloc.close();
    room.socket.dispose();
  });

  Future<PartyGameState> says(List<Map<String, dynamic>> messages) async {
    for (final m in messages) {
      room.channel.says(m);
    }
    await pumpEventQueue();
    return bloc.state;
  }

  Future<PartyGameState> send(PartyGameEvent event) async {
    bloc.add(event);
    await pumpEventQueue();
    return bloc.state;
  }

  Future<PartyGameState> start({String mode = 'race', String current = 'me'}) =>
      says([gameStart(mode: mode, current: current), turn(current)]);

  test('opens the room socket with the token', () {
    expect(
      room.channel.uri.toString(),
      'wss://example.test/api/v1/ws/party/r1?token=tok',
    );
    expect(bloc.state.link, PartyLink.open);
    expect(bloc.state.phase, PartyGamePhase.connecting);
    expect(bloc.state.table, isNull);
  });

  test('game_start and turn: the table, local player first', () async {
    final state = await start();
    final table = state.table!;

    expect(state.phase, PartyGamePhase.playing);
    expect(state.pot, 60);
    expect(table.players.map((p) => p.id), ['me', 'b', 'a']);
    expect(table.players.map((p) => p.count), [60, 60, 60]);
    expect(table.mode, PartyMode.race);
    expect(table.isMyTurn, isTrue);
    expect(table.round, 1);
    expect(table.turnSeconds, 12);
    expect(table.secondsLeft, 12);
    expect(table.words, isEmpty);
    expect(table.nextLetter, isNull);
    expect(table.rules, const [
      PartyRule(PartyRuleKind.reverse, 'ق'),
      PartyRule(PartyRuleKind.skip, 'ش'),
      PartyRule(PartyRuleKind.choose, 'ک'),
    ]);
  });

  test('turn: a later round, its shorter clock and demands', () async {
    await start();
    final state = await says([
      turn('b', ms: 10500, round: 3, nextLetter: 'ن', minLetters: 5),
    ]);
    expect(state.currentId, 'b');
    expect(state.round, 3);
    expect(state.turnSeconds, 11);
    expect(state.secondsLeft, 11);
    expect(state.nextLetter, 'ن');
    expect(state.minLetters, 5);
    expect(state.table!.isMyTurn, isFalse);
  });

  test('timer_update moves the clock', () async {
    await start();
    final state = await says([
      {'type': 'timer_update', 'player_id': 'me', 'remaining_ms': 7400},
    ]);
    expect(state.secondsLeft, 8);
    expect(state.turnSeconds, 12);
    expect(state.chooseSecondsLeft, isNull);
  });

  test('word_accepted: chain, number, delta and flight', () async {
    await start();
    var state = await says([accepted('me', 'کتاب', count: 56)]);
    expect(state.table!.words, ['کتاب']);
    expect(state.nextLetter, 'ب');
    expect(state.table!.me.count, 56);
    expect(state.deltas, {'me': -4});
    expect(state.flight, PartyFlight(seq: 1, word: 'کتاب', toId: 'me'));

    state = await says([accepted('b', 'باران', count: 55)]);
    expect(state.table!.words, ['کتاب', 'باران']);
    expect(state.deltas, {'b': -5});
    expect(state.flight!.seq, 2);
  });

  test('word_accepted in elimination carries no number', () async {
    await start(mode: 'elimination');
    final state = await says([accepted('me', 'کتاب')]);
    expect(state.table!.me.count, 0);
    expect(state.deltas, isEmpty);
  });

  test('word_rejected: a notice for all, the reason for its sender', () async {
    await start();
    var state = await says([
      {
        'type': 'word_rejected',
        'player_id': 'b',
        'reason': 'not_in_dictionary',
      },
    ]);
    expect(
      state.notice,
      const PartyNotice(PartyNoticeKind.rejected, playerId: 'b'),
    );
    expect(state.rejection, isNull);

    final mine = {
      'type': 'word_rejected',
      'player_id': 'me',
      'reason': 'too_short_rule',
    };
    state = await says([mine]);
    expect(state.rejection!.code, 'too_short_rule');
    final first = state.rejection;
    state = await says([mine]);
    expect(state.rejection, isNot(first), reason: 'the same miss twice');

    state = await says([accepted('me', 'کتاب', count: 56)]);
    expect(state.rejection, isNull);
    expect(state.notice, isNull);
  });

  test('rule_fired reverse turns the direction', () async {
    await start();
    final state = await says([
      accepted('a', 'اتاق', count: 56),
      ruleFired('reverse', target: 'b', direction: 'ccw'),
      turn('b'),
    ]);
    expect(state.table!.clockwise, isFalse);
    expect(state.notice, const PartyNotice(PartyNoticeKind.reversed));
  });

  test('rule_fired skip stays on screen for the next turn', () async {
    await start();
    var state = await says([
      accepted('a', 'آتش', count: 57),
      ruleFired('skip', target: 'me'),
      turn('b'),
    ]);
    expect(state.skippedId, 'me');
    expect(
      state.notice,
      const PartyNotice(PartyNoticeKind.skipped, playerId: 'me'),
    );
    state = await says([accepted('b', 'شیر', count: 57), turn('a')]);
    expect(state.skippedId, isNull);
  });

  test('choose_window, its ticks, and rule_fired choose', () async {
    await start();
    var state = await says([
      accepted('me', 'اشک', count: 57),
      {'type': 'choose_window', 'player_id': 'me', 'deadline_ms': 5000},
    ]);
    expect(state.table!.choosing, isTrue);
    expect(state.chooseSecondsLeft, 5);
    expect(state.table!.canChoose('a'), isTrue);
    expect(state.table!.canChoose('me'), isFalse);

    state = await says([
      {'type': 'timer_update', 'player_id': 'me', 'remaining_ms': 3200},
    ]);
    expect(state.chooseSecondsLeft, 4);

    state = await says([ruleFired('choose', by: 'me', target: 'a'), turn('a')]);
    expect(state.table!.choosing, isFalse);
    expect(
      state.notice,
      const PartyNotice(PartyNoticeKind.chose, playerId: 'a'),
    );
  });

  test('a choose window that runs out just passes the turn', () async {
    await start();
    final state = await says([
      {'type': 'choose_window', 'player_id': 'me', 'deadline_ms': 5000},
      turn('b'),
    ]);
    expect(state.table!.choosing, isFalse);
  });

  test('rule_fired plus in a race: the target\'s new number', () async {
    await start();
    final state = await says([
      accepted('a', 'برف', count: 57),
      ruleFired('plus', target: 'me', penalty: 5, count: 65),
    ]);
    expect(state.table!.me.count, 65);
    expect(state.deltas, {'a': -3, 'me': 5});
    expect(
      state.notice,
      const PartyNotice(PartyNoticeKind.plusCount, playerId: 'me'),
    );
  });

  test('rule_fired plus in elimination: a minimum length', () async {
    await start(mode: 'elimination');
    final state = await says([
      accepted('a', 'برف'),
      ruleFired('plus', target: 'me', minLetters: 5),
      turn('me', nextLetter: 'ف', minLetters: 5),
    ]);
    expect(state.table!.minLetters, 5);
    expect(
      state.notice,
      const PartyNotice(PartyNoticeKind.plusLength, playerId: 'me'),
    );
  });

  test('timeout adds the race penalty', () async {
    await start();
    final state = await says([
      {'type': 'timeout', 'player_id': 'me', 'penalty': 5, 'count': 65},
      turn('b'),
    ]);
    expect(state.table!.me.count, 65);
    expect(state.deltas, {'me': 5});
    expect(
      state.notice,
      const PartyNotice(PartyNoticeKind.timeout, playerId: 'me'),
    );
  });

  test('player_out by timeout: still watching', () async {
    await start(mode: 'elimination');
    final state = await says([playerOut('me', 'timeout'), turn('b')]);
    expect(state.phase, PartyGamePhase.playing);
    expect(state.table!.me.out, isTrue);
    expect(state.table!.isMyTurn, isFalse);
    expect(state.link, PartyLink.open);
  });

  test('player_out of somebody else greys their seat', () async {
    await start();
    final state = await says([playerOut('b', 'left')]);
    expect(state.player('b')!.out, PartyOutReason.left);
    expect(
      state.notice,
      const PartyNotice(PartyNoticeKind.eliminated, playerId: 'b'),
    );
  });

  for (final reason in ['afk', 'left']) {
    test('player_out ($reason) of me: removed, and no reconnect', () async {
      await start();
      var state = await says([playerOut('me', reason)]);
      expect(state.phase, PartyGamePhase.removed);

      room.channel.serverCloses();
      await pumpEventQueue();
      state = bloc.state;
      expect(state.link, PartyLink.ended);
      expect(state.phase, PartyGamePhase.removed);
      expect(room.channels, hasLength(1));
    });
  }

  test('my removal can end the game: the result still arrives', () async {
    await start();
    final state = await says([
      playerOut('me', 'afk'),
      gameOver([('a', 1, 60), ('b', 0, 0), ('me', 0, 0)]),
    ]);
    expect(state.phase, PartyGamePhase.finished);
    expect(state.result!.mine.place, 0);
  });

  test('game_over: the result, best first', () async {
    await start();
    final state = await says([
      accepted('me', 'کتاب', count: 0),
      gameOver(
        [('me', 1, 42), ('b', 2, 18), ('a', 3, 0)],
        chain: [('me', 'کتاب')],
      ),
    ]);
    final result = state.result!;
    expect(state.phase, PartyGamePhase.finished);
    expect(state.currentId, '');
    expect(result.mode, PartyMode.race);
    expect(result.fee, 20);
    expect(result.placings.map((p) => p.player.id), ['me', 'b', 'a']);
    expect(result.mine.payout, 42);
    expect(result.mine.player.count, 0);
    expect(state.chain, const [PartyChainWord('me', 'کتاب')]);
  });

  test('room_state while active replaces everything (reconnect)', () async {
    await start();
    await says([accepted('me', 'کتاب', count: 56)]);
    final state = await says([
      roomState(
        snapshotJson(
          status: 'active',
          players: [
            seatJson('a', count: 50),
            seatJson('me', seat: 1, count: 56),
            seatJson('b', seat: 2, count: 70, out: 'left'),
          ],
          game: gameJson(
            current: 'a',
            direction: 'ccw',
            round: 2,
            turnMs: 11000,
            deadlineMs: 4200,
            chain: [
              {'player_id': 'me', 'word': 'کتاب'},
              {'player_id': 'b', 'word': 'باران'},
            ],
          ),
        ),
      ),
    ]);
    expect(state.currentId, 'a');
    expect(state.clockwise, isFalse);
    expect(state.round, 2);
    expect(state.turnSeconds, 11);
    expect(state.secondsLeft, 5);
    expect(state.table!.words, ['کتاب', 'باران']);
    expect(state.player('b')!.out, PartyOutReason.left);
    expect(state.flight, isNull);
    expect(state.deltas, isEmpty);
  });

  test('room_state during a pick keeps the round\'s turn length', () async {
    final state = await says([
      roomState(
        snapshotJson(
          status: 'active',
          game: gameJson(
            round: 3,
            turnMs: 5000,
            deadlineMs: 2100,
            choosing: true,
          ),
        ),
      ),
    ]);
    expect(state.turnSeconds, 10);
    expect(state.chooseSecondsLeft, 3);
  });

  test('room_state finished (reconnect): the result', () async {
    final state = await says([
      roomState(
        snapshotJson(
          status: 'finished',
          game: gameJson(
            current: '',
            places: [
              {'player_id': 'a', 'place': 1, 'payout': 42},
              {'player_id': 'me', 'place': 2, 'payout': 18},
              {'player_id': 'b', 'place': 3, 'payout': 0},
            ],
          ),
        ),
      ),
    ]);
    expect(state.phase, PartyGamePhase.finished);
    expect(state.result!.mine.place, 2);
  });

  test('rematch: kept on the result until I ask to sit again', () async {
    await start(mode: 'elimination');
    await says([
      gameOver([('me', 1, 42), ('b', 2, 18), ('a', 3, 0)]),
    ]);

    // Somebody else asked first.
    var state = await says([
      roomState(snapshotJson(players: [seatJson('a', count: null)])),
    ]);
    expect(state.phase, PartyGamePhase.finished);
    expect(state.rematchOpen, isTrue);
    expect(state.result, isNotNull);

    await send(const PartyRematchRequested());
    expect(room.channel.moves.last, {'type': 'rematch'});

    state = await says([
      roomState(
        snapshotJson(
          players: [
            seatJson('a', count: null),
            seatJson('me', seat: 1, count: null),
          ],
        ),
      ),
    ]);
    expect(state.phase, PartyGamePhase.waitingRoom);

    // Closing now hands the connection to the waiting room.
    await bloc.close();
    expect(room.socket.link, PartyLink.open);
  });

  for (final reason in [
    'wait_timeout',
    'host_gone',
    'game_started',
    'rooms_disabled',
  ]) {
    test('room_closed $reason: closed, or the result kept', () async {
      await start();
      var state = await says([
        {'type': 'room_closed', 'reason': reason},
      ]);
      expect(state.phase, PartyGamePhase.closed);
      expect(state.closedReason, reason);

      room.channel.serverCloses();
      await pumpEventQueue();
      expect(bloc.state.link, PartyLink.ended);
      expect(room.channels, hasLength(1));
    });
  }

  test('room_closed after the result keeps it, without a rematch', () async {
    await start();
    final state = await says([
      gameOver([('me', 1, 42), ('b', 2, 18), ('a', 3, 0)]),
      {'type': 'room_closed', 'reason': 'wait_timeout'},
    ]);
    expect(state.phase, PartyGamePhase.finished);
    expect(state.closedReason, 'wait_timeout');
    final sent = room.channel.moves.length;
    await send(const PartyRematchRequested());
    expect(room.channel.moves, hasLength(sent));
  });

  for (final code in [
    'not_room_host',
    'not_enough_players',
    'players_not_ready',
    'already_in_room',
    'room_full',
    'insufficient_coins',
    'internal_error',
    'rooms_disabled',
  ]) {
    test('error $code: its Persian text', () async {
      await start();
      final state = await says([
        {'type': 'error', 'code': code},
      ]);
      expect(state.error!.code, code);
      expect(state.error!.text, errorMessageFor(code));
      expect(translatedErrorCodes, contains(code));
    });
  }

  test('Eitaa build: a written message is dropped, a preset one shows', () async {
    asEitaaBuild();
    await start();
    final state = await says([
      {
        'type': 'taunt',
        'player_id': 'b',
        'taunt': '_custom',
        'custom': true,
        'text': 'سلام',
      },
      {'type': 'taunt', 'player_id': 'me', 'taunt': 'hurry_up', 'text': 'زود!'},
    ]);
    expect(state.taunts.keys, ['me']);
  });

  test('taunt and taunt_rejected', () async {
    await start();
    var state = await says([
      {'type': 'taunt', 'player_id': 'b', 'taunt': 'hurry_up', 'text': 'زود!'},
    ]);
    expect(state.taunt!.playerId, 'b');
    expect(state.taunt!.code, 'hurry_up');
    expect(state.taunt!.text, 'زود!');

    // Each player's last one is kept beside their seat, never the first again.
    final first = state.taunts['b']!;
    state = await says([
      {'type': 'taunt', 'player_id': 'b', 'taunt': 'hurry_up', 'text': 'زود!'},
      {
        'type': 'taunt',
        'player_id': 'me',
        'taunt': '_custom',
        'custom': true,
        'text': 'سلام',
      },
    ]);
    expect(state.taunts.keys, unorderedEquals(['b', 'me']));
    expect(state.taunts['me']!.text, 'سلام');
    expect(state.taunts['b']!.seq, greaterThan(first.seq));
    expect(state.table!.taunts, state.taunts);

    state = await says([
      {'type': 'taunt_rejected', 'reason': 'rate_limited'},
    ]);
    expect(state.tauntRejection!.code, 'rate_limited');
  });

  test('pong, unknown and broken messages change nothing', () async {
    final before = await start();
    final state = await says([
      {'type': 'pong'},
      {'type': 'something_new'},
      {'type': 'turn', 'player_id': 7},
    ]);
    expect(state, before);
  });

  test('moves go out only when they are mine to make', () async {
    await start();
    await send(const PartyWordSubmitted(' کتاب '));
    expect(room.channel.moves.last, {'type': 'submit_word', 'word': 'کتاب'});

    await says([
      {'type': 'choose_window', 'player_id': 'me', 'deadline_ms': 5000},
    ]);
    await send(const PartyWordSubmitted('باران'));
    await send(const PartyNextChosen('me'));
    expect(room.channel.moves, hasLength(1));
    await send(const PartyNextChosen('b'));
    expect(room.channel.moves.last, {
      'type': 'choose_next',
      'player_id': 'b',
    });

    await says([turn('b')]);
    await send(const PartyWordSubmitted('باران'));
    await send(const PartyNextChosen('a'));
    await send(const PartyRematchRequested());
    expect(room.channel.moves, hasLength(2));

    await send(const PartyTauntSent('hurry_up'));
    expect(room.channel.moves.last, {
      'type': 'send_taunt',
      'taunt': 'hurry_up',
    });

    await send(const PartyMessageSent('سلام بچه‌ها'));
    expect(room.channel.moves.last, {
      'type': 'send_message',
      'text': 'سلام بچه‌ها',
    });
  });

  test('leaving sends leave and stays off', () async {
    await start();
    final state = await send(const PartyGameLeft());
    expect(state.phase, PartyGamePhase.left);
    expect(room.channel.moves.last, {'type': 'leave'});
    expect(room.channel.sinkClosed, isTrue);
    expect(room.socket.link, PartyLink.idle);
  });

  test('closing mid-game drops the connection', () async {
    await start();
    await bloc.close();
    expect(room.socket.link, PartyLink.idle);
  });
}
