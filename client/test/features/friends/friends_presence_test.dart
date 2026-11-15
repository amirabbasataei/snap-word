import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/z_presence_badge.dart';
import 'package:wordchain/features/friends/cubit/friends_cubit.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/friends/view/widgets/friends_list_card.dart';

import '../../helpers/z_test_app.dart';

class _Repo extends Fake implements FriendsRepository {
  List<FriendModel> friends = const [
    FriendModel(userId: 'f1', username: 'مریم', weeklyScore: 0, online: true),
    FriendModel(userId: 'f2', username: 'حسین', weeklyScore: 0),
  ];
  int fetches = 0;

  @override
  Future<List<FriendModel>> fetchFriends() async {
    fetches++;
    return friends;
  }

  @override
  Future<List<PendingRequest>> fetchPendingRequests() async => const [];

  @override
  Future<List<PendingChallenge>> fetchPendingChallenges() async => const [];
}

class _Socket extends Fake implements UserSocketService {
  final _events = StreamController<WebSocketEvent>.broadcast();
  final _connected = StreamController<void>.broadcast();

  @override
  Stream<WebSocketEvent> get events => _events.stream;
  @override
  Stream<void> get connected => _connected.stream;

  void emit(String type, [Map<String, dynamic> data = const {}]) =>
      _events.add(WebSocketEvent(type, {'type': type, ...data}));
  void reconnect() => _connected.add(null);
}

Map<String, bool> _playing(FriendsState s) => {
  for (final f in (s as FriendsLoaded).friends) f.userId: f.playing,
};

Map<String, bool> _dots(FriendsState s) => {
  for (final f in (s as FriendsLoaded).friends) f.userId: f.online,
};

void main() {
  late _Repo repo;
  late _Socket socket;
  late FriendsCubit cubit;

  setUp(() async {
    repo = _Repo();
    socket = _Socket();
    cubit = FriendsCubit(repository: repo, socket: socket);
    await cubit.load();
  });

  tearDown(() => cubit.close());

  test('the list carries the server presence', () {
    expect(_dots(cubit.state), {'f1': true, 'f2': false});
  });

  test('a presence event flips only that friend, without a request', () async {
    socket.emit('presence', {'user_id': 'f2', 'online': true});
    await pumpEventQueue();
    expect(_dots(cubit.state), {'f1': true, 'f2': true});

    socket.emit('presence', {'user_id': 'f1', 'online': false});
    await pumpEventQueue();
    expect(_dots(cubit.state), {'f1': false, 'f2': true});
    expect(repo.fetches, 1, reason: 'presence must not reload the list');
  });

  test('presence of someone who is not a friend is ignored', () async {
    final before = cubit.state;
    socket.emit('presence', {'user_id': 'stranger', 'online': true});
    await pumpEventQueue();
    expect(identical(cubit.state, before), isTrue);
  });

  test('friends_changed and a socket reconnect reload the list', () async {
    socket.emit('friends_changed', {'reason': 'accepted'});
    await pumpEventQueue();
    expect(repo.fetches, 2);

    repo.friends = [
      const FriendModel(userId: 'f1', username: 'مریم', weeklyScore: 0),
    ];
    socket.reconnect(); // events missed while offline are re-read
    await pumpEventQueue();
    expect(repo.fetches, 3);
    expect(_dots(cubit.state), {'f1': false});
  });

  test('FriendModel.fromJson reads playing, and only for an online friend', () {
    FriendModel parse(Map<String, dynamic> extra) =>
        FriendModel.fromJson({'user_id': 'f', 'username': 'x', ...extra});
    expect(parse({'online': true, 'playing': true}).playing, isTrue);
    expect(parse({'online': true}).playing, isFalse, reason: 'old server');
    expect(parse({'online': false, 'playing': true}).playing, isFalse);
  });

  test(
    'a presence event with playing flips only that friend, no reload',
    () async {
      socket.emit('presence', {
        'user_id': 'f1',
        'online': true,
        'playing': true,
      });
      await pumpEventQueue();
      expect(_playing(cubit.state), {'f1': true, 'f2': false});
      expect(_dots(cubit.state), {'f1': true, 'f2': false});

      // The match ends: still online, no longer playing.
      socket.emit('presence', {
        'user_id': 'f1',
        'online': true,
        'playing': false,
      });
      await pumpEventQueue();
      expect(_playing(cubit.state), {'f1': false, 'f2': false});
      expect(_dots(cubit.state), {'f1': true, 'f2': false});
      expect(repo.fetches, 1, reason: 'presence must not reload the list');
    },
  );

  test(
    'going offline clears playing, even if the event claims otherwise',
    () async {
      socket.emit('presence', {
        'user_id': 'f1',
        'online': true,
        'playing': true,
      });
      await pumpEventQueue();
      socket.emit('presence', {
        'user_id': 'f1',
        'online': false,
        'playing': true,
      });
      await pumpEventQueue();
      expect(_playing(cubit.state)['f1'], isFalse);
      expect(_dots(cubit.state)['f1'], isFalse);
    },
  );

  test('a presence event that changes nothing emits nothing', () async {
    socket.emit('presence', {'user_id': 'f1', 'online': true, 'playing': true});
    await pumpEventQueue();
    final before = cubit.state;
    socket.emit('presence', {'user_id': 'f1', 'online': true, 'playing': true});
    await pumpEventQueue();
    expect(identical(cubit.state, before), isTrue);
  });

  group('«(در حال بازی)» in the friends row', () {
    const suffix = '(در حال بازی)';

    setUpAll(loadVazirmatn);

    Future<void> show(
      WidgetTester tester,
      List<FriendModel> friends, {
      double width = 360,
    }) async {
      await tester.pumpWidget(
        zTestApp(
          Center(
            child: SizedBox(
              width: width,
              child: FriendsListCard(
                friends: friends,
                totalFriends: friends.length,
                invited: const {},
                onInvite: (_) {},
                onRemove: (_) {},
                onAddFriend: () {},
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('shows only for a playing friend and keeps the green dot', (
      tester,
    ) async {
      expect(ZPresenceBadge.playingSuffix, suffix);
      await show(tester, const [
        FriendModel(
          userId: 'a',
          username: 'مریم',
          weeklyScore: 0,
          online: true,
          playing: true,
        ),
        FriendModel(
          userId: 'b',
          username: 'حسین',
          weeklyScore: 0,
          online: true,
        ),
        FriendModel(userId: 'c', username: 'نیلوفر', weeklyScore: 0),
      ]);
      expect(find.text(suffix), findsOneWidget);
      // Two online dots (one playing, one idle), one offline.
      expect(find.byKey(const ValueKey('presence-online')), findsNWidgets(2));
      expect(find.byKey(const ValueKey('presence-offline')), findsOneWidget);

      // The suffix is on the name line, right after the name (RTL: to its left).
      final name = tester.getRect(find.text('مریم'));
      final tag = tester.getRect(find.text(suffix));
      expect(tag.right, lessThanOrEqualTo(name.left + 0.5));
      expect((tag.center.dy - name.center.dy).abs(), lessThan(8));
    });

    testWidgets('screen readers hear the state on the dot', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, const [
        FriendModel(
          userId: 'a',
          username: 'مریم',
          weeklyScore: 0,
          online: true,
          playing: true,
        ),
      ]);
      expect(
        find.bySemanticsLabel(RegExp('آنلاین، در حال بازی')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('a long name ellipsises, the suffix stays, nothing overflows', (
      tester,
    ) async {
      await show(tester, [
        FriendModel(
          userId: 'a',
          username: 'ا' * 60,
          weeklyScore: 0,
          online: true,
          playing: true,
        ),
      ], width: 280);
      expect(tester.takeException(), isNull);
      expect(find.text(suffix), findsOneWidget);
      final tag = tester.getRect(find.text(suffix));
      final card = tester.getRect(find.byType(FriendsListCard));
      expect(card.contains(tag.center), isTrue);
      final nameBox = tester.renderObject<RenderBox>(find.text('ا' * 60));
      expect(nameBox.size.width, lessThan(280));
    });
  });

  testWidgets(
    'the dot is green when online, red when offline, none if unknown',
    (tester) async {
      Future<void> show(bool? online) => tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Center(
              child: ZPresenceBadge(
                online: online,
                size: 42,
                child: const SizedBox(width: 42, height: 42),
              ),
            ),
          ),
        ),
      );
      Color? dotColor(String key) {
        final box = tester.widget<Container>(find.byKey(ValueKey(key)));
        return (box.decoration as BoxDecoration).color;
      }

      await show(true);
      expect(dotColor('presence-online'), ZColors.light.online);
      expect(find.bySemanticsLabel(ZPresenceBadge.onlineLabel), findsOneWidget);

      await show(false);
      expect(dotColor('presence-offline'), ZColors.light.offline);
      expect(
        find.bySemanticsLabel(ZPresenceBadge.offlineLabel),
        findsOneWidget,
      );

      await show(null);
      expect(find.byKey(const ValueKey('presence-online')), findsNothing);
      expect(find.byKey(const ValueKey('presence-offline')), findsNothing);

      // Green and red must be told apart.
      expect(ZColors.light.online, isNot(ZColors.light.offline));
      expect(ZColors.dark.online, isNot(ZColors.dark.offline));
    },
  );
}
