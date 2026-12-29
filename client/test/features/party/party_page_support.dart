import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/services/ad_service.dart';
import 'package:wordchain/core/services/share_service.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/utils/tab_refresh.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_room_keeper.dart';
import 'package:wordchain/features/party/party_routes.dart';
import 'package:wordchain/features/party/view/party_game_page.dart';
import 'package:wordchain/features/party/view/party_tab_page.dart';
import 'package:wordchain/features/party/view/party_waiting_page.dart';
import 'package:wordchain/features/profile/data/profile_repository.dart';
import 'package:wordchain/features/words/data/word_suggestions_repository.dart';

import '../../helpers/game_fakes.dart';
import 'party_data_support.dart';

const signedIn = AuthAuthenticated(userId: 'me', username: 'من', coins: 500);

/// An auth cubit the test can move to another account.
class PageAuth extends FakeAuthCubit {
  PageAuth(super.current);

  final _states = StreamController<AuthState>.broadcast();
  AuthState? _now;

  @override
  AuthState get state => _now ?? current;

  @override
  Stream<AuthState> get stream => _states.stream;

  @override
  bool get isGuest => state is! AuthAuthenticated;

  void become(AuthState next) {
    _now = next;
    _states.add(next);
  }
}

class PageUserSocket extends Fake implements UserSocketService {
  final _events = StreamController<WebSocketEvent>.broadcast();
  final _connected = StreamController<void>.broadcast();

  @override
  Stream<WebSocketEvent> get events => _events.stream;
  @override
  Stream<void> get connected => _connected.stream;

  void reconnects() => _connected.add(null);

  void says(String type, [Map<String, dynamic> data = const {}]) =>
      _events.add(WebSocketEvent(type, {'type': type, ...data}));
}

class _Ads extends Fake implements AdService {
  @override
  bool get rewardedEnabled => false;
}

class PageFriends extends Fake implements FriendsRepository {
  List<FriendModel> friends = const [
    FriendModel(userId: 'f1', username: 'سارا', weeklyScore: 0, invited: true),
  ];

  @override
  Future<List<FriendModel>> fetchFriends() async => friends;
}

class PageShare extends Fake implements ShareService {
  final codes = <String>[];

  @override
  Future<void> shareRoomCode(String code) async => codes.add(code);
}

class PageWords extends Fake implements WordSuggestionsRepository {
  final flagged = <(String, WordFlagReason)>[];

  @override
  Future<bool> flagWord(String word, WordFlagReason reason) async {
    flagged.add((word, reason));
    return false;
  }
}

class PageProfile extends Fake implements ProfileRepository {
  bool premium = false;

  @override
  Future<PremiumPerks> fetchPerks() async => PremiumPerks(isPremium: premium);
}

/// The three group room pages in a router of their own, over [FakeServer] and
/// [FakeRoomSocket].
class PartyPages {
  PartyPages({AuthState auth = signedIn}) : auth = PageAuth(auth) {
    server.routes[configRoute] = Reply.data(configJson());
    server.routes[listRoute] = Reply.data({
      'rooms': [summaryJson('r1')],
    });
    server.routes[mineRoute] = Reply.data({'room': null});
  }

  final server = FakeServer();
  final room = FakeRoomSocket();
  final PageAuth auth;
  final userSocket = PageUserSocket();
  final friends = PageFriends();
  final share = PageShare();
  final profile = PageProfile();
  final words = PageWords();
  final bus = TabRefreshBus();
  late final GoRouter router;
  late final PartyRoomKeeper keeper;

  Future<void> register() async {
    await GetIt.I.reset();
    GetIt.I
      ..registerSingleton<AuthCubit>(auth)
      ..registerSingleton<PartyRepository>(server.repo)
      ..registerSingleton<PartySocket>(room.socket)
      ..registerSingleton<UserSocketService>(userSocket)
      ..registerSingleton<FriendsRepository>(friends)
      ..registerSingleton<ShareService>(share)
      ..registerSingleton<ProfileRepository>(profile)
      ..registerSingleton<WordSuggestionsRepository>(words)
      ..registerSingleton<AdService>(_Ads())
      ..registerSingleton<TabRefreshBus>(bus);
  }

  Widget app() {
    router = GoRouter(
      initialLocation: PartyRoutes.list,
      routes: [
        GoRoute(
          path: PartyRoutes.list,
          builder: (_, _) => const PartyTabPage(),
        ),
        GoRoute(
          path: PartyRoutes.waitingPattern,
          builder: (_, s) => PartyWaitingPage(roomId: s.pathParameters['id']!),
        ),
        GoRoute(
          path: PartyRoutes.game,
          builder:
              (_, s) =>
                  PartyGamePage(roomId: (s.extra as PartyGameArgs).roomId),
        ),
        GoRoute(
          path: '/daily',
          builder: (_, _) => const Scaffold(body: Text('daily')),
        ),
        GoRoute(
          path: '/home',
          builder: (_, _) => const Scaffold(body: Text('home')),
        ),
        GoRoute(
          path: '/game',
          builder: (_, _) => const Scaffold(body: Text('solo')),
        ),
      ],
    );
    keeper = PartyRoomKeeper(
      socket: room.socket,
      repository: server.repo,
      router: router,
      overlay: () => router.routerDelegate.navigatorKey.currentState?.overlay,
      online: userSocket.connected,
    );
    GetIt.I.registerSingleton<PartyRoomKeeper>(keeper);
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      theme: AppTheme.light,
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
    );
  }

  /// Pumps the app at a phone size and waits for the list.
  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    await register();
    await tester.pumpWidget(app());
    await settle(tester);
  }

  /// The server says [message] on the room socket.
  Future<void> says(WidgetTester tester, Map<String, dynamic> message) async {
    room.channel.says(message);
    await settle(tester);
  }

  /// Takes the pages down, so no socket or countdown timer outlives the test.
  Future<void> close(WidgetTester tester) async {
    ZToast.dismiss();
    await tester.pumpWidget(const SizedBox());
    keeper.dispose();
    room.socket.dispose();
    await settle(tester);
    await GetIt.I.reset();
  }
}

/// `pumpAndSettle` cannot be used: the loading blocks and mascots loop.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}
