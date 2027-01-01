import 'dart:async';

import 'package:wordchain/core/router/current_route.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/firebase_options.dart';
import 'package:wordchain/core/router/app_router.dart';
import 'package:wordchain/core/router/eitaa_back_button.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/core/services/ad_service.dart';
import 'package:wordchain/core/services/analytics_service.dart';
import 'package:wordchain/core/services/app_version.dart';
import 'package:wordchain/core/services/audio_service.dart';
import 'package:wordchain/core/services/challenge_watcher.dart';
import 'package:wordchain/core/services/dictionary_delta_service.dart';
import 'package:wordchain/core/services/dictionary_service.dart';
import 'package:wordchain/core/services/eitaa/eitaa_web_app.dart';
import 'package:wordchain/core/services/notification_service.dart';
import 'package:wordchain/core/services/store_purchase_service.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/theme/app_theme.dart';
import 'package:wordchain/core/theme/theme_cubit.dart';
import 'package:wordchain/features/app_update/app_update_prompter.dart';
import 'package:wordchain/features/app_update/cubit/app_update_cubit.dart';
import 'package:wordchain/features/tournament/cubit/tournaments_cubit.dart';
import 'package:wordchain/features/app_update/data/app_store_launcher.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/messages/cubit/messages_cubit.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_room_keeper.dart';
import 'package:wordchain/features/party/party_session.dart';
import 'package:wordchain/features/rewards/cubit/rewards_cubit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Load dictionary before runApp so isValid() is ready immediately
  final dictionaryService = DictionaryService();
  await dictionaryService.load();

  // Wire DI
  await configureDependencies(dictionaryService);

  // Admin-approved words/removals over the bundled list: the cached delta is
  // applied now (synchronous), the refresh runs in the background.
  getIt<DictionaryDeltaService>().start();

  await getIt<AdService>().init();

  // Resolve auth state (AuthGuest or AuthAuthenticated) before building the
  // router so redirect never sees AuthInitial/AuthLoading on first evaluation.
  await getIt<AuthCubit>().init();

  // Build router after DI + auth are fully ready
  final eitaaBack =
      PlatformFeatures.eitaa ? EitaaBackButton(getIt<EitaaWebApp>()) : null;
  getIt.registerSingleton<GoRouter>(
    buildAppRouter(observers: [if (eitaaBack != null) eitaaBack]),
  );
  eitaaBack?.attach(getIt<GoRouter>());

  // Product analytics: buffered locally, uploaded in batches (never awaited
  // here — it must not gate the first frame).
  final analytics = getIt<AnalyticsService>();
  RouterScreenTracker(getIt<GoRouter>(), analytics);
  unawaited(analytics.start());

  // Finishes Bazaar purchases that were paid but not delivered/consumed.
  final auth = getIt<AuthCubit>();
  if (PlatformFeatures.storePurchases) {
    getIt<StorePurchaseService>().start(
      Stream.multi((c) {
        String? id(AuthState s) => s is AuthAuthenticated ? s.userId : null;
        c.add(id(auth.state));
        final sub = auth.stream.map(id).distinct().listen(c.add);
        c.onCancel = sub.cancel;
      }),
    );
  }

  // One event socket for the signed-in player replaces every poll: the server
  // pushes «friend accepted your challenge» and «new invitation».
  final userSocket = getIt<UserSocketService>();
  userSocket.setSignedIn(auth.state is AuthAuthenticated);
  auth.stream
      .map((s) => s is AuthAuthenticated)
      .distinct()
      .listen(userSocket.setSignedIn);
  userSocket.start();
  ChallengeWatcher(
    repository: getIt<FriendsRepository>(),
    auth: auth,
    router: getIt<GoRouter>(),
    socket: userSocket,
  ).start();
  // New invitations (friend request / challenge) refresh the bell and the
  // Friends badge; (re)connecting catches up on what arrived while offline.
  userSocket.events
      .where((e) => e.type == 'inbox_changed')
      .listen((_) => unawaited(getIt<MessagesCubit>().refresh()));
  userSocket.connected.listen((_) {
    unawaited(getIt<MessagesCubit>().refresh());
    unawaited(getIt<RewardsCubit>().refresh());
  });
  // A new prize (admin gift, referral, streak, rank) lights the gift badge now.
  userSocket.events
      .where((e) => e.type == 'rewards_changed')
      .listen((_) => unawaited(getIt<RewardsCubit>().refresh()));

  // Group rooms: invitations become a toast and a card, and signing out closes
  // the room socket. Registered for the foreground-push handler below.
  final roomKeeper = PartyRoomKeeper(
    socket: getIt<PartySocket>(),
    repository: getIt<PartyRepository>(),
    router: getIt<GoRouter>(),
    overlay: () => rootNavigatorKey.currentState?.overlay,
    online: userSocket.connected,
  );
  getIt.registerSingleton<PartyRoomKeeper>(roomKeeper);
  getIt.registerSingleton<PartySession>(
    PartySession(
      userSocket: userSocket,
      initialAuth: auth.state,
      authChanges: auth.stream,
      socket: getIt<PartySocket>(),
      keeper: roomKeeper,
      repository: getIt<PartyRepository>(),
      messages: getIt<MessagesCubit>(),
      router: getIt<GoRouter>(),
      overlay: () => rootNavigatorKey.currentState?.overlay,
    )..start(),
  );

  // The Tournament tab's list and its «new» dot, guests included (they have no
  // event socket): read at start and on every return to the app.
  unawaited(getIt<TournamentsCubit>().load());
  AppLifecycleListener(
    onResume: () => unawaited(getIt<TournamentsCubit>().load()),
  );

  // A mandatory update blocks the game with a dialog, the notes of the
  // version just installed are shown once; neither gates the first frame.
  AppUpdatePrompter(
    cubit: getIt<AppUpdateCubit>(),
    router: getIt<GoRouter>(),
    launcher: getIt<AppStoreLauncher>(),
    build: AppVersion.buildNumber,
    context: () => rootNavigatorKey.currentState?.overlay?.context,
  ).start();

  // Firebase must never gate the first frame: on a device without push
  // config (e.g. the iOS simulator) its calls can hang rather than throw.
  if (PlatformFeatures.pushNotifications) unawaited(_initFirebase());

  runApp(const WordChainApp());

  // Audio is decoration: started after the first frame, failures only log.
  unawaited(getIt<AudioService>().init());
}

/// Firebase + push setup, run in the background after `runApp`. Failures (and
/// hangs, via the timeout) only disable push — they never block the app.
Future<void> _initFirebase() async {
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final notifications = getIt<NotificationService>();
    await notifications.init();
    // Register this device for pushes whenever a user is signed in (covers
    // app start, login and signup). Logout deregisters in AuthCubit. The OS
    // permission itself is asked from the Friends tab, after an explanation.
    final auth = getIt<AuthCubit>();
    void registerIfSignedIn(AuthState state) {
      if (state is AuthAuthenticated) {
        unawaited(notifications.registerToken());
      }
    }

    registerIfSignedIn(auth.state);
    auth.stream
        .distinct((a, b) => a.runtimeType == b.runtimeType)
        .listen(registerIfSignedIn);
  } catch (e) {
    Logger().w('Firebase init skipped: $e');
  }
}

class WordChainApp extends StatefulWidget {
  const WordChainApp({super.key});

  @override
  State<WordChainApp> createState() => _WordChainAppState();
}

class _WordChainAppState extends State<WordChainApp> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    // Listen to FCM notification payloads and deep-link into the app.
    // FCM doesn't display pushes while the app is open — surface them in-app.
    GetIt.instance<NotificationService>().foregroundStream.listen((message) {
      final n = message.notification;
      if (n == null) return;
      // The socket already showed this invitation, with its join button.
      if (GetIt.instance<PartySession>().isInvitePush(n.title)) return;
      // A banner over the live game covers the controls and distracts mid-turn:
      // keep it for the bell (badge + messages screen) instead.
      final router = GetIt.instance<GoRouter>();
      if (isInGameRoute(router)) {
        GetIt.instance<MessagesCubit>().addMissed(n.title ?? '', n.body ?? '');
        return;
      }
      // The push may be an invitation: reload so the bell and the Friends
      // badge count it now rather than at the next tab tap.
      unawaited(GetIt.instance<MessagesCubit>().refresh());
      // Same chunky toast as every in-app notice, not a Material SnackBar.
      final overlay = rootNavigatorKey.currentState?.overlay;
      if (overlay == null) return;
      final title = (n.title ?? '').trim();
      final body = (n.body ?? '').trim();
      ZToast.showOn(
        overlay,
        title.isNotEmpty ? title : body,
        message: title.isNotEmpty && body.isNotEmpty ? body : null,
        duration: const Duration(seconds: 6),
      );
    });
    GetIt.instance<NotificationService>().payloadStream.listen((route) {
      if (route != null && route.isNotEmpty) {
        GetIt.instance<GoRouter>().go(route);
      }
    });
    GetIt.instance<GoRouter>().routerDelegate.addListener(_dismissToastInGame);
  }

  @override
  void dispose() {
    GetIt.instance<GoRouter>().routerDelegate.removeListener(
      _dismissToastInGame,
    );
    super.dispose();
  }

  // The messenger sits above the router, so a toast raised just before the
  // game opens (e.g. «challenge accepted», which is also what pushes the
  // challenger into the room) would otherwise linger over the game screen.
  void _dismissToastInGame() {
    if (isInGameRoute(GetIt.instance<GoRouter>())) {
      _messengerKey.currentState?.clearSnackBars();
      ZToast.dismiss();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ThemeCubit, ThemeMode>(
      bloc: getIt<ThemeCubit>(),
      builder: (context, themeMode) {
        return MaterialApp.router(
          // On the web this is the browser tab's title.
          title: kIsWeb ? 'زنجیر' : 'WordChain',
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: themeMode,
          scaffoldMessengerKey: _messengerKey,
          routerConfig: getIt<GoRouter>(),
          debugShowCheckedModeBanner: false,
          // Persian is RTL; the widget tree itself is not yet audited for
          // RTL layout screen-by-screen (see REDESIGN_PLAN.md Stage 1), but
          // the app-wide reading direction must be correct regardless.
          builder:
              (context, child) => Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
        );
      },
    );
  }
}
