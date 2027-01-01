import 'package:wordchain/core/utils/persian_digits.dart';

abstract final class GameConstants {
  // Mirrors config.EntryFeeCoins on the backend: each human in a 1v1 match pays
  // this to start, and the winner takes the whole pot (2 × fee). Free vs AI.
  static const int entryFeeCoins = 20;
  static const int entryFeePot = entryFeeCoins * 2;
  static const int classicTurnTimerSec = 15;

  /// Daily Challenge variants («نوع چالش»): the letter position that links
  /// two words — the next word's Nth letter (half-spaces not counted) must be
  /// the previous word's last letter, and the first word carries the day's
  /// letter at that position. 1 is the classic rule. Each variant is its own
  /// daily (attempt, retry, board, prizes). Mirrors `config.DailyVariant*`.
  static const List<int> dailyVariants = [1, 2, 3];
  static const int dailyVariantClassic = 1;

  /// Turn timer of each Daily variant: a fixed 2nd/3rd letter is slower to
  /// find. Mirrors `config.DailyVariantTimerSec`.
  static const Map<int, int> dailyVariantTimerSec = {1: 15, 2: 20, 3: 25};

  static int dailyTurnTimerSec(int variant) =>
      dailyVariantTimerSec[variant] ?? classicTurnTimerSec;

  /// The turn timer of a single-player run: a Daily run uses its variant's.
  static int turnTimerSecFor(String mode, int linkPosition) =>
      mode == 'daily' ? dailyTurnTimerSec(linkPosition) : classicTurnTimerSec;

  /// How long matchmaking waits for a human before pairing the player with
  /// the AI (mirrors `config.AIFallbackWaitSec`).
  static const int matchmakingAiFallbackSec = 30;

  /// How long a friend challenge stays answerable (backend: 24h expiry).
  static const int challengeValidHours = 24;

  /// Prizes of the top three, 1st → 3rd (mirror `config.CoinWeeklyRank1..3` and
  /// `config.CoinDailyRank1..3`); claimed from the inbox after the reset.
  static const List<int> weeklyPrizeCoins = [500, 300, 100];
  static const List<int> dailyPrizeCoins = [100, 60, 30];

  // «جام» (Elo rating, Phase 25). Mirror config.RatingStart,
  // config.RatingPairCapPerDay and config.WeeklyMinRatedGames: the server
  // decides, the UI only states them.
  static const int ratingStart = 1000;
  static const int ratingPairCapPerDay = 3;
  static const int weeklyMinRatedGames = 5;
  static const int continueWindowSec = 15;
  static const int reconnectGraceSec = 30; // server holds the room this long
  static const int continueCostCoins = 25;

  // Taunt limits, per player (mirror config.TauntCooldownSec / TauntMaxPerMatch;
  // the server enforces them, the tray only states them).
  static const int tauntCooldownSec = 5;
  static const int tauntMaxPerMatch = 8;
  // Longest free-text message a subscriber may send (config.CustomMessageMaxRunes;
  // it shares the taunts' cooldown and cap).
  static const int customMessageMaxRunes = 60;

  /// What the server sends as a taunt's id when a player wrote the text.
  static const String customMessageId = '_custom';
  static const int guestHintUsesPerSession = 5;

  // Launch splash. The intro choreography is 2.4 s (SplashTimeline); it then
  // holds the finished composition and fades out. Nothing loads during it —
  // main() has already finished DI and auth — so these are pure branding time.
  static const int splashHoldMs = 500;
  static const int splashExitMs = 300;
  // Reduced motion: the finished composition is shown still for this long.
  static const int splashReducedMs = 600;

  // Power-ups: a use comes out of the owned inventory first, otherwise it costs
  // coins (server-authoritative). Mirror config.CoinHint/ExtraTime/Shield.
  static const Map<String, int> powerupCostCoins = {
    'hint': 10,
    'extra_time': 15,
    'shield': 20,
  };
  static const int extraTimeBonusSec = 8;
  static const int rewardedAdCoins = 20; // mirrors config.CoinRewardedAd

  /// Sign-up gifts (mirror `config.CoinWelcome` / `CoinReferralSignup` /
  /// `CoinReferralRedeem`): every new account gets the welcome bonus; a valid
  /// referral code adds the signup bonus on top, or the redeem bonus when it
  /// is entered after login.
  static const int welcomeBonusCoins = 50;
  static const int referralSignupCoins = 100;
  static const int referralRedeemCoins = 50;

  /// Paid to the inviter (inbox reward) for every linked referral — mirrors
  /// `config.CoinReferralInviter`.
  static const int referralInviterCoins = 50;

  /// Paid (inbox reward) to the first signed-in player who suggested a word
  /// the admin approved — mirrors `config.CoinWordSuggestion`.
  static const int wordSuggestionCoins = 25;

  /// Mirrors `config.MinWordLength`. Two-letter words (آب، دل، در…) are legal;
  /// AI levels have their own, higher minimums (`ai_opponent.dart`).
  static const int minWordLength = 2;
  static const int dailyRetryCostCoins = 25;

  // Phase 17 (زنجیر redesign) — Lives, adopted for solo (classic + daily
  // modes) only; see REDESIGN_PLAN.md §1 decision 1. AI keeps instant-loss.
  // Multiplayer also keeps instant-loss, permanently: Stage 4 decided
  // *against* extending lives there — the server is fully authoritative
  // for word validation with no grace period (word_rejected → loss_event
  // immediately), so a lives chip would be decorative and misleading. See
  // REDESIGN_PLAN.md §5's "Decision-table items resolved for this stage".
  static const int soloLives = 2;

  // Long-word bonus (SCORING_PLAN.md S6): no bonus up to [longWordBonusFrom]
  // letters, then [longWordBonusPerLetter] points per extra letter, added to
  // the turn score in every mode. Mirrors `config.LongWordBonusFrom` /
  // `LongWordBonusPerLetter`; the server recomputes Daily scores with them.
  static const int longWordBonusFrom = 6;

  /// The turn timer ticks audibly for the player's own turn once this many
  /// seconds (or fewer) are left.
  static const int tickFromSeconds = 5;
  static const int longWordBonusPerLetter = 15;

  /// How long a room waits for its second player before the server cancels it
  /// (mirrors `config.RoomWaitTimeoutSec`).
  static const int roomWaitTimeoutSec = 120;

  /// The waiting screen stays hidden for this long after entering a room, so a
  /// `game_start` that arrives right away (both players joined together) never
  /// flashes it.
  static const Duration roomWaitRevealDelay = Duration(milliseconds: 1500);

  /// The waiting screen's ring and number turn coral for the last seconds
  /// (canvas ZWaitOpp 22b).
  static const int roomWaitLateSeconds = 10;

  /// How long the «حریفت اومد» state (canvas 22c) stays before the match
  /// opens by itself; «شروع بازی» skips the wait. Short on purpose: the
  /// server's turn timer has already started.
  static const Duration roomFoundHold = Duration(milliseconds: 1200);

  // Group rooms «اتاق» (Phase 31): ranges and defaults of ROOMS_PLAN.md § 1,
  // mirroring `config.Party*`. `GET /rooms/config` is the authority; these are
  // only the fallback when it gives no answer.
  static const int partyMinSeats = 3;
  static const int partyMaxSeats = 6;
  static const int partyDefaultSeats = 4;
  static const List<int> partyFeeOptions = [0, 20, 50, 100];
  static const int partyDefaultFee = 20;
  static const int partyTurnSecMin = 8;
  static const int partyTurnSecMax = 20;
  static const int partyTurnSecDefault = 12;

  /// How much the turn timer drops after each round.
  static const List<double> partyDropOptions = [0, 0.5, 1, 1.5, 2];
  static const double partyDropDefault = 0;
  static const int partyFloorSecMin = 3;
  static const int partyFloorSecMax = 8;
  static const int partyFloorSecDefault = 5;
  static const int partyTargetMin = 40;
  static const int partyTargetMax = 120;
  static const int partyTargetStep = 10;
  static const int partyTargetDefault = 60;
  static const int partyTimeoutPenalty = 5;
  static const int partyChooseSec = 5;
  static const int partyPlusMinLetters = 5;
  static const int partyFirstPrizePercent = 70;
  static const int partyPlusPenalty = 5;

  /// The server holds a disconnected player's seat this long.
  static const int partyReconnectSec = 30;

  // The room socket's own pacing (client only).
  static const int partyReconnectMaxBackoffSec = 8;
  static const int partyConnectTimeoutSec = 8;
  static const int partyPingSec = 5;
  static const int partyMaxUnansweredPings = 2;

  /// A private room's code: the referral codes' alphabet, without 0/O/1/I.
  static const int partyCodeLength = 6;

  /// Letters a rule can be put on (§ 1.4).
  static const List<String> partyRuleLetters = [
    'ا',
    'ب',
    'ت',
    'د',
    'ر',
    'ز',
    'س',
    'ش',
    'ع',
    'ف',
    'ق',
    'ک',
    'ل',
    'م',
    'ن',
    'و',
    'ه',
  ];

  /// Level titles by minimum level (levels themselves come from the server).
  static const List<(int, String)> levelTitles = [
    (1, 'تازه‌کار'),
    (5, 'واژه‌جو'),
    (10, 'واژه‌باز'),
    (20, 'واژه‌ساز'),
    (35, 'استاد واژه'),
  ];

  static String levelTitle(int level) =>
      levelTitles
          .lastWhere((t) => level >= t.$1, orElse: () => levelTitles.first)
          .$2;

  // Daily Challenge prizes, paid as claimable rewards at Iran midnight. Mirror
  // config.CoinDailyRank1..3 / CoinDailyComplete on the backend.
  static const List<int> dailyRankPrizes = [100, 60, 30];
  static const int dailyCompletePrize = 10;
}

/// The taunt rule as the player reads it (tray sub-line, rejection toast).
String tauntRuleText() =>
    'هر ${toPersianDigits(GameConstants.tauntCooldownSec)} ثانیه یک طعنه · '
    'تا ${toPersianDigits(GameConstants.tauntMaxPerMatch)} طعنه در هر بازی';
