import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/core/database/app_database.dart';
import 'package:wordchain/core/network/dio_client.dart';
import 'package:wordchain/core/services/eitaa/eitaa_web_app.dart';
import 'package:wordchain/core/services/analytics_service.dart';
import 'package:wordchain/core/services/audio_service.dart';
import 'package:wordchain/core/services/dictionary_delta_service.dart';
import 'package:wordchain/core/services/dictionary_service.dart';
import 'package:wordchain/core/services/notification_service.dart';
import 'package:wordchain/core/services/perks_catalog_service.dart';
import 'package:wordchain/core/services/ad_service.dart';
import 'package:wordchain/core/services/legal_links.dart';
import 'package:wordchain/core/services/billing_gateway.dart';
import 'package:wordchain/core/services/monetization_service.dart';
import 'package:wordchain/core/services/store_purchase_service.dart';
import 'package:wordchain/core/services/share_service.dart';
import 'package:wordchain/core/services/sync_service.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/core/theme/theme_cubit.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';
import 'package:wordchain/features/daily/data/daily_repository.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/game/data/game_repository.dart';
import 'package:wordchain/core/utils/tab_refresh.dart';
import 'package:wordchain/core/utils/page_reload.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/features/messages/cubit/messages_cubit.dart';
import 'package:wordchain/features/messages/data/inbox_repository.dart';
import 'package:wordchain/features/rewards/cubit/rewards_cubit.dart';
import 'package:wordchain/features/rewards/data/rewards_repository.dart';
import 'package:wordchain/features/leaderboard/data/leaderboard_repository.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';
import 'package:wordchain/features/tournament/data/http_tournament_repository.dart';
import 'package:wordchain/features/tournament/cubit/tournaments_cubit.dart';
import 'package:wordchain/features/lobby/data/lobby_repository.dart';
import 'package:wordchain/features/app_update/cubit/app_update_cubit.dart';
import 'package:wordchain/features/app_update/data/app_store_launcher.dart';
import 'package:wordchain/features/app_update/data/app_version_repository.dart';
import 'package:wordchain/features/app_update/data/web_deployed_build.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/profile/data/profile_repository.dart';
import 'package:wordchain/features/words/data/word_suggestions_repository.dart';

final getIt = GetIt.instance;

Future<void> configureDependencies(DictionaryService dictionaryService) async {
  final prefs = await SharedPreferences.getInstance();

  // Primitives
  getIt.registerSingleton<SharedPreferences>(prefs);
  getIt.registerSingleton<DictionaryService>(dictionaryService);

  // Theme
  getIt.registerLazySingleton<ThemeCubit>(() => ThemeCubit(prefs));

  // Database
  getIt.registerLazySingleton<AppDatabase>(() => AppDatabase());

  // DAOs — resolved from the database instance via generated accessors
  getIt.registerLazySingleton<MatchDao>(() => getIt<AppDatabase>().matchDao);
  getIt.registerLazySingleton<UsedWordDao>(
    () => getIt<AppDatabase>().usedWordDao,
  );
  getIt.registerLazySingleton<StatsDao>(() => getIt<AppDatabase>().statsDao);
  getIt.registerLazySingleton<PowerupCacheDao>(
    () => getIt<AppDatabase>().powerupCacheDao,
  );
  getIt.registerLazySingleton<AnalyticsDao>(
    () => getIt<AppDatabase>().analyticsDao,
  );

  // Network
  getIt.registerLazySingleton<DioClient>(
    () => DioClient(getIt<SharedPreferences>()),
  );

  // Services
  getIt.registerLazySingleton<AnalyticsService>(
    () => AnalyticsService(
      store: getIt<AnalyticsDao>(),
      dio: getIt<DioClient>().dio,
      prefs: prefs,
    ),
  );
  getIt.registerLazySingleton<AudioService>(() => AudioService(prefs: prefs));
  getIt.registerLazySingleton<WebSocketService>(() => WebSocketService());
  getIt.registerLazySingleton<NotificationService>(
    () => NotificationService(getIt<DioClient>().dio),
  );
  // Made at once: the SDK must be asked before the router touches the URL.
  if (PlatformFeatures.eitaa) {
    getIt.registerSingleton<EitaaWebApp>(EitaaWebApp());
  }
  getIt.registerLazySingleton<ShareService>(
    () => ShareService(
      inviteCode: () async {
        final auth = getIt<AuthCubit>();
        return auth.isGuest ? null : await auth.fetchMyReferralCode();
      },
      sendText:
          PlatformFeatures.shareSheet
              ? null
              : (text, {link}) async =>
                  getIt<EitaaWebApp>().share(text, link: link),
    ),
  );
  getIt.registerLazySingleton<LegalLinks>(
    () => LegalLinks(
      opener:
          PlatformFeatures.eitaa
              ? (url) async {
                getIt<EitaaWebApp>().openLink(url);
                return true;
              }
              : null,
    ),
  );
  getIt.registerLazySingleton<AdService>(() => AdService());
  getIt.registerLazySingleton<MonetizationService>(
    () => MockMonetizationService(initialCoins: 100),
  );
  getIt.registerLazySingleton<StorePurchaseService>(
    () => StorePurchaseService(
      gateway: PoolakeyGateway(),
      dio: getIt<DioClient>().dio,
      userId: () {
        final s = getIt<AuthCubit>().state;
        return s is AuthAuthenticated ? s.userId : null;
      },
      onCoins: (coins) => getIt<AuthCubit>().setCoins(coins),
    ),
  );
  getIt.registerLazySingleton<SyncService>(
    () => SyncService(
      prefs: getIt<SharedPreferences>(),
      dio: getIt<DioClient>().dio,
      matchDao: getIt<MatchDao>(),
      statsDao: getIt<StatsDao>(),
      powerupCacheDao: getIt<PowerupCacheDao>(),
    ),
  );

  // Auth
  getIt.registerLazySingleton<AuthRepository>(
    () => AuthRepository(
      dio: getIt<DioClient>().dio,
      prefs: getIt<SharedPreferences>(),
    ),
  );
  // A socket handshake cannot carry the Dio interceptor's refresh, so renew
  // an expired (or nearly expired) access token before connecting.
  Future<String?> socketToken() async {
    var token = prefs.getString('jwt_access_token');
    final left = token == null ? null : jwtSecondsLeft(token);
    if (token != null && (left == null || left < 60)) {
      try {
        await getIt<AuthRepository>().refreshToken();
        token = prefs.getString('jwt_access_token');
      } catch (_) {
        // Offline or rejected: try the stored token; the retry backs off.
      }
    }
    return token;
  }

  getIt.registerLazySingleton<UserSocketService>(
    () => UserSocketService(
      wsBaseUrl: () => DioClient.baseUrl.replaceFirst('http', 'ws'),
      tokenProvider: socketToken,
    ),
  );

  // Group rooms «اتاق»: their own socket, never the 1v1 game's.
  getIt.registerLazySingleton<PartyRepository>(
    () => PartyRepository(dio: getIt<DioClient>().dio),
  );
  getIt.registerLazySingleton<PartySocket>(
    () => PartySocket(
      socket: WebSocketService(),
      wsBaseUrl: () => DioClient.baseUrl.replaceFirst('http', 'ws'),
      tokenProvider: socketToken,
      grace:
          () => Duration(
            seconds: getIt<PartyRepository>().lastConfig.reconnectSeconds,
          ),
    ),
  );
  getIt.registerLazySingleton<AuthCubit>(
    () => AuthCubit(
      authRepository: getIt<AuthRepository>(),
      syncService: getIt<SyncService>(),
      notificationService: getIt<NotificationService>(),
      eitaa: PlatformFeatures.eitaa ? getIt<EitaaWebApp>() : null,
    ),
  );

  // Game
  getIt.registerLazySingleton<GameRepository>(
    () => GameRepository(
      db: getIt<AppDatabase>(),
      matchDao: getIt<MatchDao>(),
      usedWordDao: getIt<UsedWordDao>(),
      dio: getIt<DioClient>().dio,
    ),
  );

  // Lobby
  getIt.registerLazySingleton<LobbyRepository>(
    () => LobbyRepository(dio: getIt<DioClient>().dio),
  );

  // Leaderboard
  getIt.registerLazySingleton<LeaderboardRepository>(
    () => LeaderboardRepository(dio: getIt<DioClient>().dio),
  );

  // Friends
  getIt.registerLazySingleton<FriendsRepository>(
    () => FriendsRepository(dio: getIt<DioClient>().dio),
  );

  // Dictionary delta + word suggestions (Phase 24)
  getIt.registerLazySingleton<DictionaryDeltaService>(
    () => DictionaryDeltaService(
      dio: getIt<DioClient>().dio,
      prefs: prefs,
      dictionary: getIt<DictionaryService>(),
    ),
  );
  getIt.registerLazySingleton<WordSuggestionsRepository>(
    () => WordSuggestionsRepository(
      dio: getIt<DioClient>().dio,
      installId: () => getIt<AnalyticsService>().installId,
    ),
  );

  // Premium taunt / avatar catalogue (server-managed)
  getIt.registerLazySingleton<PerksCatalogService>(
    () => PerksCatalogService(dio: getIt<DioClient>().dio, prefs: prefs),
  );

  // App updates: «a newer version exists» (profile badge/button, mandatory
  // dialog) and the notes shown once after updating.
  getIt.registerLazySingleton<AppVersionRepository>(
    () => AppVersionRepository(
      dio: getIt<DioClient>().dio,
      deployedBuild:
          PlatformFeatures.storeUpdates ? null : WebDeployedBuild().read,
    ),
  );
  getIt.registerLazySingleton<AppStoreLauncher>(
    () => AppStoreLauncher(
      reload: PlatformFeatures.storeUpdates ? null : reloadPage,
    ),
  );
  getIt.registerLazySingleton<AppUpdateCubit>(
    () => AppUpdateCubit(repo: getIt<AppVersionRepository>(), prefs: prefs),
  );

  // Profile
  getIt.registerLazySingleton<ProfileRepository>(
    () => ProfileRepository(dio: getIt<DioClient>().dio),
  );

  // Tournament («تورنمنت»). MockTournamentRepository stays for widget and golden tests.
  getIt.registerLazySingleton<TournamentRepository>(
    () => HttpTournamentRepository(dio: getIt<DioClient>().dio),
  );
  getIt.registerLazySingleton<TournamentsCubit>(
    () => TournamentsCubit(
      getIt<TournamentRepository>(),
      prefs: prefs,
      socket: getIt<UserSocketService>(),
    ),
  );

  // Daily challenge
  getIt.registerLazySingleton<DailyRepository>(
    () => DailyRepository(dio: getIt<DioClient>().dio),
  );

  // Rewards
  getIt.registerLazySingleton<RewardsRepository>(
    () => RewardsRepository(dio: getIt<DioClient>().dio),
  );
  getIt.registerLazySingleton<RewardsCubit>(
    () => RewardsCubit(
      repo: getIt<RewardsRepository>(),
      auth: getIt<AuthCubit>(),
    ),
  );

  getIt.registerLazySingleton<TabRefreshBus>(TabRefreshBus.new);

  // Messages (friend requests + challenges)
  getIt.registerLazySingleton<InboxRepository>(
    () => InboxRepository(dio: getIt<DioClient>().dio),
  );
  getIt.registerLazySingleton<MessagesCubit>(
    () => MessagesCubit(
      repo: getIt<FriendsRepository>(),
      inbox: getIt<InboxRepository>(),
      auth: getIt<AuthCubit>(),
    ),
  );
}
