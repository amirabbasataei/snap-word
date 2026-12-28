import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/view/party_game_screen.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

import '../../helpers/z_test_app.dart';
import 'party_data_support.dart';
import 'party_page_support.dart';

/// The player went back from the waiting room and is somewhere else in the app.
void main() {
  setUpAll(loadVazirmatn);

  Future<PartyPages> keptAt(WidgetTester tester, String path) async {
    final p = PartyPages();
    p.server.routes[mineRoute] = Reply.data({'room': refJson('r1')});
    await p.open(tester);
    await tester.tap(find.text(PartyCopy.resume));
    await settle(tester);
    p.room.channel.open();
    await p.says(tester, roomState(snapshotJson()));
    await tester.binding.handlePopRoute();
    await settle(tester);
    p.router.go(path);
    await settle(tester);
    expect(currentRoutePath(p.router), path);
    expect(p.keeper.roomId, 'r1');
    return p;
  }

  testWidgets('the game opens by itself, on the same socket', (tester) async {
    final p = await keptAt(tester, '/home');
    await p.says(tester, gameStart());

    expect(currentRoutePath(p.router), '/party-game');
    expect(find.byType(PartyGameView), findsOneWidget);
    expect(p.room.channels, hasLength(1));
    expect(p.keeper.roomId, isNull);
    await p.close(tester);
  });

  testWidgets('a game that starts while the page is closing opens too', (
    tester,
  ) async {
    final p = PartyPages();
    p.server.routes[mineRoute] = Reply.data({'room': refJson('r1')});
    await p.open(tester);
    await tester.tap(find.text(PartyCopy.resume));
    await settle(tester);
    p.room.channel.open();
    await p.says(tester, roomState(snapshotJson()));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 20));
    await p.says(tester, gameStart());
    await settle(tester);

    expect(currentRoutePath(p.router), '/party-game');
    await p.close(tester);
  });

  testWidgets('a room that closes while the page is closing pops only it', (
    tester,
  ) async {
    final p = PartyPages();
    p.server.routes[mineRoute] = Reply.data({'room': refJson('r1')});
    await p.open(tester);
    p.router.go('/home');
    await settle(tester);
    p.router.push('/rooms/r1');
    await settle(tester);
    p.room.channel.open();
    await p.says(tester, roomState(snapshotJson()));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 20));
    await p.says(tester, {'type': 'room_closed', 'reason': 'wait_timeout'});

    expect(currentRoutePath(p.router), '/home');
    expect(p.keeper.roomId, isNull);
    expect(p.room.socket.link, PartyLink.idle);
    await p.close(tester);
  });

  testWidgets('says who sits down, and that the full room starts', (
    tester,
  ) async {
    final p = await keptAt(tester, '/home');
    final four = [...threeSeats(), seatJson('c', seat: 3)];
    await p.says(tester, roomState(snapshotJson(players: four)));
    expect(find.text(PartyCopy.joinedRoom('نام c')), findsOneWidget);

    await p.says(
      tester,
      roomState(snapshotJson(players: four, startInMs: 3000)),
    );
    expect(find.text(PartyCopy.startsIn(3)), findsOneWidget);
    await p.close(tester);
  });

  testWidgets('says nothing about bots', (tester) async {
    final p = await keptAt(tester, '/home');
    await p.says(
      tester,
      roomState(snapshotJson(players: [...threeSeats(), botJson(1, seat: 3)])),
    );
    expect(find.text(PartyCopy.joinedRoom('نام bot:1')), findsNothing);
    await p.close(tester);
  });

  testWidgets('says why the room closed, and lets go of it', (tester) async {
    final p = await keptAt(tester, '/home');
    await p.says(tester, {'type': 'room_closed', 'reason': 'wait_timeout'});

    expect(find.text(PartyCopy.closedReason('wait_timeout')), findsOneWidget);
    expect(currentRoutePath(p.router), '/home');
    expect(p.keeper.roomId, isNull);
    expect(p.room.socket.link, PartyLink.idle);
    await p.close(tester);
  });

  testWidgets('away while another game is on screen, back after it', (
    tester,
  ) async {
    final p = await keptAt(tester, '/home');
    p.router.push('/game');
    await settle(tester);
    expect(p.room.channel.sinkClosed, isTrue);
    expect(p.room.channel.moves, isEmpty); // away, not left
    expect(p.keeper.roomId, 'r1');

    p.router.pop();
    await settle(tester);
    expect(p.room.channels, hasLength(2));
    p.room.channel.open();
    await p.says(tester, gameStart());
    expect(currentRoutePath(p.router), '/party-game');
    await p.close(tester);
  });

  testWidgets('the seat went while the other game was on', (tester) async {
    final p = await keptAt(tester, '/home');
    p.router.push('/game');
    await settle(tester);
    p.server.routes[mineRoute] = Reply.data({'room': null});
    p.router.pop();
    await settle(tester);

    expect(find.text(PartyCopy.seatGone), findsOneWidget);
    expect(p.keeper.roomId, isNull);
    expect(p.room.channels, hasLength(1));
    await p.close(tester);
  });

  testWidgets('a connection given up comes back with the event socket', (
    tester,
  ) async {
    final p = await keptAt(tester, '/home');
    p.room.channel.serverCloses();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(p.room.socket.link, PartyLink.lost);
    expect(p.keeper.roomId, 'r1');

    final tried = p.room.channels.length;
    p.userSocket.reconnects();
    await settle(tester);
    expect(p.room.channels.length, greaterThan(tried));
    p.room.channel.open();
    await settle(tester);
    expect(p.room.socket.link, PartyLink.open);
    await p.close(tester);
  });
}
