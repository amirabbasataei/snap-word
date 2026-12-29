import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/utils/tab_refresh.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/view/widgets/z_exit_confirm.dart';
import 'package:wordchain/features/game/view/widgets/z_persian_keyboard.dart';
import 'package:wordchain/features/game/view/widgets/z_taunt_tray.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/view/party_game_screen.dart';
import 'package:wordchain/features/party/view/party_invite_dialog.dart';
import 'package:wordchain/features/party/view/party_list_screen.dart';
import 'package:wordchain/features/party/view/party_over_screen.dart';
import 'package:wordchain/features/party/view/party_waiting_screen.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_room_card.dart';
import 'package:wordchain/features/party/view/widgets/party_taunts.dart';
import 'package:wordchain/features/words/data/word_suggestions_repository.dart';
import 'package:wordchain/features/words/view/flag_word_dialog.dart';

import '../../helpers/z_test_app.dart';
import 'party_data_support.dart';
import 'party_page_support.dart';

void main() {
  setUpAll(loadVazirmatn);

  int listCalls(PartyPages p) =>
      p.server.calls.where((c) => c == listRoute).length;

  group('the rooms tab', () {
    testWidgets('switched off: closed, with nothing to press', (tester) async {
      final p = PartyPages();
      p.server.routes[configRoute] = Reply.data(configJson(enabled: false));
      await p.open(tester);

      expect(find.text(PartyCopy.closed), findsOneWidget);
      expect(find.text(PartyCopy.quickJoin), findsNothing);
      expect(find.text(PartyCopy.create), findsNothing);
      expect(find.text(PartyCopy.joinCode), findsNothing);
      await p.close(tester);
    });

    testWidgets('a server without rooms is closed rooms, not an error', (
      tester,
    ) async {
      final p = PartyPages();
      p.server.routes.clear();
      await p.open(tester);

      expect(find.text(PartyCopy.closed), findsOneWidget);
      expect(tester.takeException(), isNull);
      await p.close(tester);
    });

    testWidgets('lists the rooms; reloads on its tab and rooms_changed', (
      tester,
    ) async {
      final p = PartyPages();
      await p.open(tester);
      expect(find.byType(PartyRoomCard), findsOneWidget);
      expect(find.text(PartyCopy.resume), findsNothing);
      final first = listCalls(p);

      p.bus.notify(MainTab.rooms);
      await settle(tester);
      expect(listCalls(p), first + 1);

      p.bus.notify(MainTab.friends);
      p.userSocket.says('rooms_changed');
      await settle(tester);
      expect(listCalls(p), first + 2);
      await p.close(tester);
    });

    testWidgets('a player with a seat gets the way back to it', (tester) async {
      final p = PartyPages();
      p.server.routes[mineRoute] = Reply.data({'room': refJson('r9')});
      await p.open(tester);

      await tester.tap(find.text(PartyCopy.resume));
      await settle(tester);
      expect(currentRoutePath(p.router), '/rooms/r9');
      await p.close(tester);
    });

    testWidgets('a guest is asked for a username before joining', (
      tester,
    ) async {
      final p = PartyPages(auth: const AuthGuest());
      await p.open(tester);

      await tester.tap(find.text(PartyCopy.quickJoin));
      await settle(tester);
      expect(find.text('اسمت چیه؟'), findsOneWidget);
      expect(p.server.calls, isNot(contains(quickJoinRoute)));
      await p.close(tester);
    });

    testWidgets('quick join opens the room', (tester) async {
      final p = PartyPages();
      p.server.routes[quickJoinRoute] = Reply.data(refJson('r1'));
      await p.open(tester);

      await tester.tap(find.text(PartyCopy.quickJoin));
      await settle(tester);
      expect(currentRoutePath(p.router), '/rooms/r1');
      await p.close(tester);
    });

    testWidgets('no open room: says so and offers to make one', (tester) async {
      final p = PartyPages();
      p.server.routes[quickJoinRoute] = Reply.error(404, 'no_open_room');
      await p.open(tester);

      await tester.tap(find.text(PartyCopy.quickJoin));
      await settle(tester);
      expect(find.text(errorMessageFor('no_open_room')), findsOneWidget);
      expect(find.text(PartyCopy.submit), findsOneWidget); // the create sheet
      await p.close(tester);
    });

    testWidgets('making a room opens it', (tester) async {
      final p = PartyPages();
      p.server.routes[createRoute] = Reply.data(refJson('r7'));
      await p.open(tester);

      await tester.tap(find.text(PartyCopy.create));
      await settle(tester);
      await tester.tap(find.text(PartyCopy.submit));
      await settle(tester);
      expect(p.server.calls, contains(createRoute));
      expect(currentRoutePath(p.router), '/rooms/r7');
      await p.close(tester);
    });
  });

  group('the waiting room', () {
    /// From the tab into room r1, as the host unless [hostId] says otherwise.
    Future<PartyPages> waiting(
      WidgetTester tester, {
      String hostId = 'me',
    }) async {
      final p = PartyPages();
      p.server.routes[quickJoinRoute] = Reply.data(refJson('r1'));
      await p.open(tester);
      await tester.tap(find.text(PartyCopy.quickJoin));
      await settle(tester);
      p.room.channel.open();
      await p.says(tester, roomState(snapshotJson(hostId: hostId)));
      return p;
    }

    testWidgets('shows the room, and the host starts it', (tester) async {
      final p = await waiting(tester);
      expect(find.byType(PartyWaitingView), findsOneWidget);
      expect(find.text('K7PM2Q'), findsOneWidget);

      await tester.tap(find.text(PartyCopy.start));
      await settle(tester);
      expect(p.room.channel.moves, [
        {'type': 'start'},
      ]);

      await tester.tap(find.text(PartyCopy.shareCode));
      expect(p.share.codes, ['K7PM2Q']);
      await p.close(tester);
    });

    testWidgets('the host fills the free seats with bots and takes one out', (
      tester,
    ) async {
      final p = await waiting(tester);
      await tester.tap(find.text(PartyCopy.addBots));
      await settle(tester);
      expect(find.text(PartyCopy.botLevelTitle), findsOneWidget);
      await tester.tap(find.text('سخت'));
      await tester.pump();
      await tester.tap(find.text(PartyCopy.botLevelStart));
      await settle(tester);
      expect(p.room.channel.moves, [
        {'type': 'add_bots', 'level': 'hard'},
      ]);

      final filled = [...threeSeats(), botJson(1, seat: 3)];
      await p.says(
        tester,
        roomState(snapshotJson(hostId: 'me', players: filled)),
      );
      expect(find.text(PartyCopy.addBots), findsNothing);
      expect(find.text(PartyCopy.botsHint), findsOneWidget);

      await tester.tap(find.bySemanticsLabel(PartyCopy.removeBot('نام bot:1')));
      await settle(tester);
      expect(p.room.channel.moves.last, {
        'type': 'remove_bot',
        'player_id': 'bot:1',
      });

      // A bot's seat can still go to a friend.
      await tester.tap(find.text(PartyCopy.invite));
      await settle(tester);
      expect(find.byType(PartyInviteDialog), findsOneWidget);
      expect(find.text(PartyCopy.freeSeats(1)), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('a guest has no say in the bots', (tester) async {
      final p = await waiting(tester, hostId: 'a');
      expect(find.text(PartyCopy.addBots), findsNothing);
      await p.says(
        tester,
        roomState(snapshotJson(players: [...threeSeats(), botJson(1, seat: 3)])),
      );
      expect(
        find.bySemanticsLabel(PartyCopy.removeBot('نام bot:1')),
        findsNothing,
      );
      await p.close(tester);
    });

    testWidgets('a server without bots: none are offered', (tester) async {
      final p = PartyPages();
      p.server.routes[configRoute] = Reply.data(configJson(bots: false));
      p.server.routes[quickJoinRoute] = Reply.data(refJson('r1'));
      await p.open(tester);
      await tester.tap(find.text(PartyCopy.quickJoin));
      await settle(tester);
      p.room.channel.open();
      await p.says(tester, roomState(snapshotJson(hostId: 'me')));
      expect(find.text(PartyCopy.start), findsOneWidget);
      expect(find.text(PartyCopy.addBots), findsNothing);
      await p.close(tester);
    });

    testWidgets('invites a friend, whatever their 1v1 invitation says', (
      tester,
    ) async {
      final p = await waiting(tester);
      p.server.routes['POST /api/v1/rooms/r1/invite'] = Reply.data({
        'invited': ['f1'],
      });
      await tester.tap(find.text(PartyCopy.invite));
      await settle(tester);
      expect(find.byType(PartyInviteDialog), findsOneWidget);
      // The friend row's own `invited` is about a 1v1 challenge.
      expect(find.text('دعوت شد'), findsNothing);

      await tester.tap(find.text('دعوت به بازی'));
      await settle(tester);
      expect(find.text('دعوت شد'), findsOneWidget);
      expect(p.server.calls, contains('POST /api/v1/rooms/r1/invite'));
      await p.close(tester);
    });

    testWidgets('✕ asks first, then leaves the room for good', (tester) async {
      final p = await waiting(tester);
      final channel = p.room.channel;

      await tester.tap(find.bySemanticsLabel(PartyCopy.leaveRoom));
      await settle(tester);
      expect(find.text(PartyCopy.leaveTitle), findsOneWidget);
      await tester.tap(find.text(PartyCopy.stay));
      await settle(tester);
      expect(channel.moves, isEmpty);
      expect(currentRoutePath(p.router), '/rooms/r1');

      await tester.tap(find.bySemanticsLabel(PartyCopy.leaveRoom));
      await settle(tester);
      await tester.tap(find.text(PartyCopy.leave));
      await settle(tester);
      expect(channel.moves, [
        {'type': 'leave'},
      ]);
      expect(currentRoutePath(p.router), '/rooms');
      expect(p.keeper.roomId, isNull);
      await p.close(tester);
    });

    testWidgets('the game starting closes the question', (tester) async {
      final p = await waiting(tester);
      await tester.tap(find.bySemanticsLabel(PartyCopy.leaveRoom));
      await settle(tester);
      await p.says(tester, gameStart());

      expect(find.text(PartyCopy.leaveTitle), findsNothing);
      expect(currentRoutePath(p.router), '/party-game');
      expect(p.room.channel.moves, isEmpty);
      await p.close(tester);
    });

    for (final (name, back) in <(String, Future<void> Function(WidgetTester))>[
      ('the arrow', (t) => t.tap(find.bySemanticsLabel(PartyCopy.back))),
      ('the system back', (t) => t.binding.handlePopRoute()),
    ]) {
      testWidgets('$name goes back and keeps the seat', (tester) async {
        final p = await waiting(tester);
        p.server.routes[mineRoute] = Reply.data({'room': refJson('r1')});
        await back(tester);
        await settle(tester);

        expect(currentRoutePath(p.router), '/rooms');
        expect(find.text(PartyCopy.seatKept), findsOneWidget);
        expect(p.room.channel.moves, isEmpty);
        expect(p.room.socket.link, PartyLink.open);
        expect(p.keeper.roomId, 'r1');

        // And the way back in, on the same connection (the toast covers it).
        ZToast.dismiss();
        await settle(tester);
        await tester.tap(find.text(PartyCopy.resume));
        await settle(tester);
        expect(find.byType(PartyWaitingView), findsOneWidget);
        expect(p.keeper.roomId, isNull);
        expect(p.room.channels, hasLength(1));
        await p.close(tester);
      });
    }

    testWidgets('back in before the page is gone: one owner, one game', (
      tester,
    ) async {
      final p = await waiting(tester);
      await tester.tap(find.bySemanticsLabel(PartyCopy.back));
      await tester.pump(const Duration(milliseconds: 20));
      p.router.push('/rooms/r1');
      for (var i = 0; i < 3; i++) {
        await settle(tester);
      }
      expect(p.keeper.roomId, isNull);

      await p.says(tester, gameStart());
      final stack = p.router.routerDelegate.currentConfiguration.matches;
      expect(
        [for (final m in stack) m.matchedLocation],
        ['/rooms', '/party-game'],
      );
      await p.close(tester);
    });

    testWidgets('a tapped push that takes the page away keeps the seat', (
      tester,
    ) async {
      final p = await waiting(tester);
      p.router.go('/home');
      for (var i = 0; i < 3; i++) {
        await settle(tester);
      }
      expect(p.keeper.roomId, 'r1');
      expect(p.room.socket.link, PartyLink.open);
      expect(p.room.channel.moves, isEmpty);
      await p.close(tester);
    });

    testWidgets('a closed room says why and goes back', (tester) async {
      final p = await waiting(tester);
      await p.says(tester, {'type': 'room_closed', 'reason': 'wait_timeout'});

      expect(find.text(PartyCopy.closedReason('wait_timeout')), findsOneWidget);
      expect(currentRoutePath(p.router), '/rooms');
      await p.close(tester);
    });

    testWidgets('opened on another device: says so, without reconnecting', (
      tester,
    ) async {
      final p = await waiting(tester);
      await p.says(tester, {'type': 'error', 'code': 'replaced'});

      expect(find.text(errorMessageFor('replaced')), findsOneWidget);
      expect(currentRoutePath(p.router), '/rooms');
      await tester.pump(const Duration(seconds: 40));
      expect(p.room.channels, hasLength(1));
      await p.close(tester);
    });

    testWidgets('a fee that cannot be paid: the dialog, on the tab', (
      tester,
    ) async {
      final p = await waiting(tester);
      await p.says(tester, {'type': 'error', 'code': 'insufficient_coins'});

      expect(currentRoutePath(p.router), '/rooms');
      expect(find.text('سکهٔ کافی نداری'), findsOneWidget);
      expect(find.textContaining('۲۰ سکه لازمه'), findsOneWidget);

      // A link of the dialog opens its page, and that page stays.
      await tester.tap(find.text('چالش روزانه'));
      await settle(tester);
      expect(currentRoutePath(p.router), '/daily');
      expect(find.text('daily'), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('the game replaces it, on the same socket', (tester) async {
      final p = await waiting(tester);
      await p.says(tester, gameStart());

      expect(currentRoutePath(p.router), '/party-game');
      expect(isInGameRoute(p.router), isTrue);
      expect(find.byType(PartyGameView), findsOneWidget);
      expect(p.room.channels, hasLength(1));
      await p.close(tester);
    });
  });

  group('the game', () {
    Future<PartyPages> playing(
      WidgetTester tester, {
      String mode = 'race',
      bool premium = false,
    }) async {
      final p = PartyPages()..profile.premium = premium;
      p.server.routes[mineRoute] = Reply.data({
        'room': refJson('r1', status: 'active'),
      });
      await p.open(tester);
      await tester.tap(find.text(PartyCopy.resume));
      await settle(tester);
      p.room.channel.open();
      await p.says(tester, gameStart(mode: mode));
      return p;
    }

    testWidgets('✕ asks first, saying the fee is lost', (tester) async {
      final p = await playing(tester);
      final channel = p.room.channel;

      await tester.tap(find.bySemanticsLabel(PartyCopy.leaveRoom));
      await settle(tester);
      expect(find.byType(ZExitConfirm), findsOneWidget);
      expect(find.textContaining('۲۰ سکهٔ ورودی'), findsOneWidget);

      await tester.tap(find.text('برمی‌گردم'));
      await settle(tester);
      expect(find.byType(ZExitConfirm), findsNothing);
      expect(channel.moves, isEmpty);

      await tester.binding.handlePopRoute(); // the system back asks too
      await settle(tester);
      await tester.tap(find.text('خروج از بازی'));
      await settle(tester);
      expect(channel.moves, [
        {'type': 'leave'},
      ]);
      expect(currentRoutePath(p.router), '/rooms');
      await p.close(tester);
    });

    testWidgets('the question closes itself when the game ends', (
      tester,
    ) async {
      final p = await playing(tester);
      await tester.tap(find.bySemanticsLabel(PartyCopy.leaveRoom));
      await settle(tester);

      await p.says(
        tester,
        gameOver([('me', 1, 42), ('a', 2, 18), ('b', 3, 0)]),
      );
      expect(find.byType(ZExitConfirm), findsNothing);
      expect(find.byType(PartyOverView), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('an eliminated player leaves without being asked', (
      tester,
    ) async {
      final p = await playing(tester, mode: 'elimination');
      final channel = p.room.channel;
      await p.says(tester, playerOut('me', 'timeout'));
      expect(find.text(PartyCopy.spectating), findsOneWidget);

      await tester.tap(find.text(PartyCopy.leave));
      await settle(tester);
      expect(find.byType(ZExitConfirm), findsNothing);
      expect(channel.moves, [
        {'type': 'leave'},
      ]);
      await p.close(tester);
    });

    Map<String, dynamic> says(String playerId, String text) => {
      'type': 'taunt',
      'player_id': playerId,
      'taunt': 'hurry_up',
      'text': text,
    };

    testWidgets('a taunt shows by its sender for a while, not as a toast', (
      tester,
    ) async {
      final p = await playing(tester);
      await p.says(tester, says('a', 'زود باش!'));

      expect(find.byType(ZToastCard), findsNothing);
      final bubble = tester.getRect(find.text('زود باش!'));
      final seats = {
        for (final id in ['me', 'a', 'b'])
          id: tester.getRect(find.byKey(ValueKey(id))),
      };
      double away(String id) => (seats[id]!.center - bubble.center).distance;
      expect(away('a'), lessThan(away('b')));
      expect(away('a'), lessThan(away('me')));

      // Mine is shown too, and each goes after its own time.
      await p.says(tester, says('me', 'سلام'));
      expect(find.text('سلام'), findsOneWidget);
      await tester.pump(
        PartyTauntLayer.visibleFor - const Duration(seconds: 1),
      );
      expect(find.text('زود باش!'), findsNothing);
      expect(find.text('سلام'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('سلام'), findsNothing);

      // The same words again are said again.
      await p.says(tester, says('a', 'زود باش!'));
      expect(find.text('زود باش!'), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('writing a message is for subscribers', (tester) async {
      final p = await playing(tester);
      await tester.tap(find.byType(ZMessageButton));
      await settle(tester);
      expect(find.text(zMessageLockedTitle), findsOneWidget);
      expect(find.text(zMessageHint), findsNothing);
      await p.close(tester);
    });

    testWidgets('a subscriber writes on anybody’s turn; my turn takes the '
        'field back', (tester) async {
      final p = await playing(tester, premium: true);
      final channel = p.room.channel;
      Future<void> type(String letter) async {
        await tester.tap(
          find.descendant(
            of: find.byType(ZPersianKeyboard),
            matching: find.text(letter),
          ),
        );
        await tester.pump();
      }

      Future<void> send() async {
        await tester.tap(find.bySemanticsLabel('بفرست'));
        await settle(tester);
      }

      await p.says(tester, turn('b'));
      await tester.tap(find.byType(ZMessageButton));
      await settle(tester);
      expect(find.text(zMessageHint), findsOneWidget);
      await type('س');
      await type('فاصله');
      await type('ل');
      await send();
      expect(channel.moves, [
        {'type': 'send_message', 'text': 'س ل'},
      ]);
      // Back to words: the key is the half-space again.
      expect(find.text('فاصله'), findsNothing);
      expect(find.text('نیم‌فاصله'), findsOneWidget);
      expect(find.text(zMessageHint), findsNothing);

      // A half-written message waits while I play my word.
      await tester.tap(find.byType(ZMessageButton));
      await settle(tester);
      await type('م');
      await p.says(tester, turn('me'));
      expect(find.text('م'), findsNWidgets(1)); // only the key
      await tester.tap(find.byType(ZMessageButton));
      await settle(tester);

      // Without a connection it is kept too.
      channel.serverCloses();
      await settle(tester);
      await send();
      expect(find.text(PartyCopy.notConnected), findsOneWidget);
      expect(channel.moves, hasLength(1));
      await p.close(tester);
    });

    testWidgets('an eliminated subscriber can write too', (tester) async {
      final p = await playing(tester, mode: 'elimination', premium: true);
      await p.says(tester, playerOut('me', 'timeout'));
      await tester.tap(find.byType(ZMessageButton));
      await settle(tester);
      expect(find.byType(ZPersianKeyboard), findsOneWidget);

      await tester.tap(find.byType(ZMessageButton));
      await settle(tester);
      expect(find.text(PartyCopy.spectating), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('a message the server turns down says why', (tester) async {
      final p = await playing(tester);
      await p.says(tester, {
        'type': 'taunt_rejected',
        'reason': 'rate_limited',
      });
      expect(find.text(tauntRuleText()), findsOneWidget);
      await p.says(tester, {
        'type': 'taunt_rejected',
        'reason': 'premium_required',
      });
      expect(find.text(errorMessageFor('premium_required')), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('taken out for idling: says so and leaves the page', (
      tester,
    ) async {
      final p = await playing(tester);
      await p.says(tester, playerOut('me', 'afk'));

      expect(find.text(PartyCopy.idleRemoved), findsOneWidget);
      expect(currentRoutePath(p.router), '/rooms');
      await p.close(tester);
    });

    testWidgets('a lost connection shows on the table', (tester) async {
      final p = await playing(tester);
      p.room.channel.serverCloses();
      await settle(tester);
      expect(find.text(PartyCopy.reconnecting), findsOneWidget);
      expect(find.byType(PartyGameView), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('the result, «دوباره», and back to the waiting room', (
      tester,
    ) async {
      final p = await playing(tester);
      await p.says(
        tester,
        gameOver([('me', 1, 42), ('a', 2, 18), ('b', 3, 0)]),
      );
      expect(find.byType(PartyOverView), findsOneWidget);
      expect(find.text(PartyCopy.resultTitle(1)), findsOneWidget);

      await tester.tap(find.text(PartyCopy.again));
      await settle(tester);
      expect(p.room.channel.moves, [
        {'type': 'rematch'},
      ]);

      await p.says(tester, roomState(snapshotJson(hostId: 'me')));
      expect(currentRoutePath(p.router), '/rooms/r1');
      expect(find.byType(PartyWaitingView), findsOneWidget);
      expect(p.room.channels, hasLength(1));
      await p.close(tester);
    });

    testWidgets('a wrong word of the game can be reported from the result', (
      tester,
    ) async {
      final p = await playing(tester);
      await p.says(
        tester,
        gameOver(
          [('a', 1, 42), ('me', 2, 18), ('b', 3, 0)],
          chain: [('a', 'کتاب'), ('me', 'باران'), ('b', 'نژند')],
        ),
      );

      await tester.tap(find.text(PartyCopy.reportWord));
      await settle(tester);
      // Every player's words, not only the local one's.
      for (final word in ['کتاب', 'باران', 'نژند']) {
        expect(find.text(word), findsOneWidget);
      }
      await tester.tap(find.text('نژند'));
      await tester.tap(find.text(WordFlagReason.notAWord.label));
      await settle(tester);
      await tester.tap(find.text('ارسال گزارش'));
      await settle(tester);
      expect(p.words.flagged, [('نژند', WordFlagReason.notAWord)]);

      // Back on the result, which is still there to report another one.
      await tester.tap(find.text('باشه'));
      await settle(tester);
      expect(find.byType(FlagWordDialog), findsNothing);
      expect(find.text(PartyCopy.reportWord), findsOneWidget);
      await p.close(tester);
    });

    testWidgets('no report button when nobody played a word', (tester) async {
      final p = await playing(tester);
      p.room.channel.says(
        roomState(
          snapshotJson(
            status: 'finished',
            game: gameJson(
              places: [
                {'player_id': 'a', 'place': 1, 'payout': 60},
                {'player_id': 'me', 'place': 2, 'payout': 0},
                {'player_id': 'b', 'place': 3, 'payout': 0},
              ],
            ),
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(PartyOverView), findsOneWidget);
      expect(find.text(PartyCopy.reportWord), findsNothing);
      await p.close(tester);
    });

    testWidgets('«خروج» on the result goes back to the tab', (tester) async {
      final p = await playing(tester);
      await p.says(
        tester,
        gameOver([('me', 2, 18), ('a', 1, 42), ('b', 3, 0)]),
      );

      await tester.tap(find.text(PartyCopy.leave));
      await settle(tester);
      expect(currentRoutePath(p.router), '/rooms');
      expect(find.byType(PartyListView), findsOneWidget);
      await p.close(tester);
    });
  });
}
