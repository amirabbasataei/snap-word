abstract final class ApiEndpoints {
  static const String _base = '/api/v1';

  // Auth
  static const String sendOtp = '$_base/auth/send-otp';
  static const String verifyOtp = '$_base/auth/verify-otp';
  static const String refresh = '$_base/auth/refresh';
  static const String usernameAccount = '$_base/auth/username-account';
  static const String eitaaSignIn = '$_base/auth/eitaa';

  // Referral
  static const String referralRedeem = '$_base/referral/redeem';
  static const String referralMe = '$_base/referral/me';

  // Rewards (claimable prizes)
  static const String rewards = '$_base/rewards';
  static String rewardClaim(String id) => '$_base/rewards/$id/claim';

  // Game
  static const String soloGame = '$_base/game/solo';
  static String game(String id) => '$_base/game/$id';
  static const String profileStats = '$_base/profile/stats';
  static const String profileUsername = '$_base/profile/username';
  static const String profilePerks = '$_base/profile/perks';
  static const String profileAvatar = '$_base/profile/avatar';
  static const String profileBadges = '$_base/profile/badges';
  static const String perksCatalog = '$_base/perks/catalog';
  static String avatarImage(String id) => '$_base/avatars/$id/image';
  static const String powerupInventory = '$_base/powerup/inventory';
  static const String powerupUse = '$_base/powerup/use';
  static const String rewardedAdClaim = '$_base/rewarded-ad/claim';
  static const String bazaarVerify = '$_base/payments/bazaar/verify';

  // App version check (public: guests are asked to update too)
  static const String appVersion = '$_base/app/version';

  // Product analytics (public; the token, when present, only links the install)
  static const String analyticsEvents = '$_base/analytics/events';

  // Word suggestions + dictionary delta (Phase 24)
  static const String wordSuggestions = '$_base/words/suggestions';
  static const String myWordSuggestions = '$_base/words/suggestions/mine';
  static const String dictionaryDelta = '$_base/dictionary/delta';

  // Tournament («تورنمنت»)
  static const String tournaments = '$_base/tournaments';
  static String tournament(String id) => '$_base/tournaments/$id';
  static String tournamentRegister(String id) =>
      '$_base/tournaments/$id/register';
  static String tournamentWaiting(String id) =>
      '$_base/tournaments/$id/waiting';
  static String tournamentReminder(String id) =>
      '$_base/tournaments/$id/reminder';
  static String tournamentBracket(String id) =>
      '$_base/tournaments/$id/bracket';
  static String tournamentMatchJoin(String id) =>
      '$_base/tournaments/$id/match/join';
  static String tournamentPrizeClaim(String id) =>
      '$_base/tournaments/$id/prize/claim';

  // Matchmaking
  static const String matchQueue = '$_base/match/queue';
  static const String matchAi = '$_base/match/ai';

  // Leaderboard
  static const String leaderboard = '$_base/leaderboard';

  // Daily challenge
  static const String daily = '$_base/daily';
  static const String dailyRetry = '$_base/daily/retry';
  static const String dailyLeaderboard = '$_base/daily/leaderboard';

  // Friends
  static const String friendsRequest = '$_base/friends/request';
  static const String friends = '$_base/friends';
  static const String friendsRequests = '$_base/friends/requests';
  static const String friendsRespond = '$_base/friends/respond';
  static String removeFriend(String friendId) => '$_base/friends/$friendId';

  // Friend challenges
  static const String challenges = '$_base/challenges';
  static String respondChallenge(String id) => '$_base/challenges/$id/respond';
  static String challenge(String id) => '$_base/challenges/$id';
  static const String challengesPending = '$_base/challenges/pending';
  static const String challengesJoinable = '$_base/challenges/joinable';

  // Admin in-app messages
  static const String inbox = '$_base/inbox';
  static String inboxRead(String id) => '$_base/inbox/$id/read';

  // Push notifications
  static const String notificationToken = '$_base/notifications/token';
}
