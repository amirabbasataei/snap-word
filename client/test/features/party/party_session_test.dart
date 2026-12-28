import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/messages/cubit/messages_cubit.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_routes.dart';
import 'package:wordchain/features/party/party_session.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

import '../../helpers/z_test_app.dart';
import 'party_data_support.dart';
import 'party_page_support.dart';

const _invite = {
  'room_id': 'r1',
  'code': 'K7PM2Q',
  'host_username': 'سارا',
  'mode': 'race',
  'fee': 20,
};

void main() {
  setUpAll(loadVazirmatn);

  late PartyPages p;
  late MessagesCubit messages;
  late PartySession session;
  late DateTime now;

  Future<void> boot(WidgetTester tester) async {
    p = PartyPages();
    now = DateTime.utc(2026, 12, 14, 12);
    p.server.routes['POST /api/v1/rooms/r1/join'] = Reply.data(refJson('r1'));
    await p.open(tester);
    messages = MessagesCubit(repo: p.friends, auth: p.auth);
    GetIt.I.registerSingleton<MessagesCubit>(messages);
    session = PartySession(
      userSocket: p.userSocket,
      initialAuth: p.auth.state,
      authChanges: p.auth.stream,
      socket: p.room.socket,
      keeper: p.keeper,
      repository: p.server.repo,
      messages: messages,
      router: p.router,
      overlay: () => p.router.routerDelegate.navigatorKey.currentState?.overlay,
      now: () => now,
    )..start();
  }

  Future<void> end(WidgetTester tester) async {
    session.dispose();
    await p.close(tester);
  }

  testWidgets('an invitation is a toast that joins, and a card', (
    tester,
  ) async {
    await boot(tester);
    p.userSocket.says('room_invite', _invite);
    await settle(tester);
    expect(find.text(PartyCopy.invitedYou('سارا')), findsOneWidget);
    expect(messages.state.roomInvites, hasLength(1));
    expect(messages.state.count, 1);

    await tester.tap(find.bySemanticsLabel(PartyCopy.inviteAccept));
    await settle(tester);
    expect(p.server.calls, contains('POST /api/v1/rooms/r1/join'));
    expect(currentRoutePath(p.router), '/rooms/r1');
    expect(messages.state.roomInvites, isEmpty);
    await end(tester);
  });

  testWidgets('two invitations to one room are one card', (tester) async {
    await boot(tester);
    p.userSocket
      ..says('room_invite', _invite)
      ..says('room_invite', _invite);
    await settle(tester);
    expect(messages.state.roomInvites, hasLength(1));
    await end(tester);
  });

  testWidgets('over a running game there is no toast, only the card', (
    tester,
  ) async {
    await boot(tester);
    p.router.push(PartyRoutes.game, extra: const PartyGameArgs('r2'));
    await settle(tester);
    p.userSocket.says('room_invite', _invite);
    await settle(tester);
    expect(find.text(PartyCopy.invitedYou('سارا')), findsNothing);
    expect(messages.state.roomInvites, hasLength(1));
    await end(tester);
  });

  testWidgets('the push that repeats it is recognised for a while', (
    tester,
  ) async {
    await boot(tester);
    expect(session.isInvitePush(PartyCopy.invitePushTitle), isFalse);
    p.userSocket.says('room_invite', _invite);
    await settle(tester);
    expect(session.isInvitePush(PartyCopy.invitePushTitle), isTrue);
    expect(session.isInvitePush('چیز دیگه'), isFalse);
    now = now.add(const Duration(minutes: 1));
    expect(session.isInvitePush(PartyCopy.invitePushTitle), isFalse);
    await end(tester);
  });

  testWidgets('signing out closes the room socket and drops invitations', (
    tester,
  ) async {
    await boot(tester);
    p.userSocket.says('room_invite', _invite);
    p.room.socket.connect('r1');
    await settle(tester);
    p.room.channel.open();
    await settle(tester);
    expect(p.room.socket.link, PartyLink.open);

    p.auth.become(const AuthGuest());
    await settle(tester);
    expect(p.room.socket.link, PartyLink.idle);
    expect(p.room.channel.sinkClosed, isTrue);
    expect(messages.state.roomInvites, isEmpty);
    await end(tester);
  });

  testWidgets('a balance change of the same account closes nothing', (
    tester,
  ) async {
    await boot(tester);
    p.room.socket.connect('r1');
    await settle(tester);
    p.room.channel.open();
    await settle(tester);

    p.auth.become(
      const AuthAuthenticated(userId: 'me', username: 'من', coins: 1),
    );
    await settle(tester);
    expect(p.room.socket.link, PartyLink.open);
    await end(tester);
  });
}
