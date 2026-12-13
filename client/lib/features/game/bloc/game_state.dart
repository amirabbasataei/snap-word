import 'package:equatable/equatable.dart';
import 'package:wordchain/features/game/data/rating_change.dart';

// Sentinel object used for nullable copyWith parameters
const _sentinel = Object();

sealed class GameState extends Equatable {
  const GameState();
}

class GameInitial extends GameState {
  const GameInitial();

  @override
  List<Object?> get props => [];
}

class GameLoading extends GameState {
  const GameLoading();

  @override
  List<Object?> get props => [];
}

class GameActive extends GameState {
  final int localMatchId; // -1 for multiplayer (server-managed)
  final String mode;
  final String opponentType;
  final List<String> wordChain;
  final List<int> wordScores; // per-word scores (only for my words)
  final int score;
  final int streak;
  final int turnTimeRemaining;
  final String? nextStartLetter;

  /// The letter position of the next word that must be [nextStartLetter]:
  /// 1 everywhere but a harder Daily variant (2 or 3).
  final int linkPosition;
  final String? hintWord;
  final int guestHintUsesLeft;
  final bool continueUsed;

  // Lives — solo opponent only, classic and daily modes (see
  // GameConstants.soloLives). AI/multiplayer opponents don't use lives and
  // always report 0 (unused).
  final int livesRemaining;
  final String? lastMistakeReason; // transient — cleared on next word/tick
  // The refused word behind [lastMistakeReason] (null for a timeout), so the
  // view can offer to report a `not_in_dictionary` word.
  final String? lastMistakeWord;

  // Multiplayer-specific (solo/AI: isMyTurn=true, rest=default)
  final bool isMyTurn;
  final String? myPlayerId;
  final String? opponentId;
  final String? opponentUsername;
  final int opponentScore;
  final List<String?> wordOwners; // parallel to wordChain — player ID per word
  final bool opponentContinueWindowActive;
  final int opponentContinueWindowRemaining;
  // Why the opponent lost (`invalid_word` | `timeout`), for the
  // opponent-deciding dialog's wording. Null until a loss_event names it.
  final String? opponentLossReason;
  final bool opponentDisconnected;

  // Power-ups. `powerupCounts` is the owned inventory (authenticated only);
  // `usedPowerups` enforces once-per-match (multiplayer, daily) / once-per-game
  // (shield); `shieldActive` is solo/AI's armed shield. `powerupNotice` is a
  // transient message — `powerupNoticeSeq` bumps so an identical message still
  // re-triggers the UI listener. `coinBalance` is the balance reported by the
  // last paid use, for the UI to push into AuthCubit.
  final Map<String, int> powerupCounts;
  final Set<String> usedPowerups;
  final bool shieldActive;
  final String? powerupNotice;
  final int powerupNoticeSeq;
  final int? coinBalance;

  // Premium perks (multiplayer): who has a subscription / avatar, as reported
  // by the server in game_start. `tauntId`/`tauntText` are the latest taunt
  // shown in the match (the server sends the text), `tauntFromMe` says whose it is, and `tauntSeq` bumps on every taunt
  // so an identical one re-triggers the bubble.
  final bool myPremium;
  final bool opponentPremium;
  final String? myAvatarId;
  final String? opponentAvatarId;
  // 1v1 «جام» of both players at game_start (null when the server sent none),
  // and whether the opponent is the AI fallback (no rating, no stakes).
  final int? myRating;
  final int? opponentRating;
  final bool opponentIsAi;
  final String? tauntId;
  final String? tauntText;
  final bool tauntFromMe;
  final int tauntSeq;

  const GameActive({
    required this.localMatchId,
    required this.mode,
    required this.opponentType,
    required this.wordChain,
    required this.wordScores,
    required this.score,
    required this.streak,
    required this.turnTimeRemaining,
    this.nextStartLetter,
    this.linkPosition = 1,
    this.hintWord,
    required this.guestHintUsesLeft,
    required this.continueUsed,
    this.livesRemaining = 0,
    this.lastMistakeReason,
    this.lastMistakeWord,
    this.isMyTurn = true,
    this.myPlayerId,
    this.opponentId,
    this.opponentUsername,
    this.opponentScore = 0,
    this.wordOwners = const [],
    this.opponentContinueWindowActive = false,
    this.opponentContinueWindowRemaining = 0,
    this.opponentLossReason,
    this.opponentDisconnected = false,
    this.powerupCounts = const {},
    this.usedPowerups = const {},
    this.shieldActive = false,
    this.powerupNotice,
    this.powerupNoticeSeq = 0,
    this.coinBalance,
    this.myPremium = false,
    this.opponentPremium = false,
    this.myAvatarId,
    this.opponentAvatarId,
    this.myRating,
    this.opponentRating,
    this.opponentIsAi = false,
    this.tauntId,
    this.tauntText,
    this.tauntFromMe = false,
    this.tauntSeq = 0,
  });

  GameActive copyWith({
    List<String>? wordChain,
    List<int>? wordScores,
    List<String?>? wordOwners,
    int? score,
    int? streak,
    int? turnTimeRemaining,
    Object? nextStartLetter = _sentinel,
    Object? hintWord = _sentinel,
    int? guestHintUsesLeft,
    bool? continueUsed,
    int? livesRemaining,
    Object? lastMistakeReason = _sentinel,
    Object? lastMistakeWord = _sentinel,
    bool? isMyTurn,
    int? opponentScore,
    bool? opponentContinueWindowActive,
    int? opponentContinueWindowRemaining,
    String? opponentLossReason,
    bool? opponentDisconnected,
    Map<String, int>? powerupCounts,
    Set<String>? usedPowerups,
    bool? shieldActive,
    String? powerupNotice,
    int? coinBalance,
    String? taunt,
    String? tauntText,
    bool? tauntFromMe,
  }) {
    return GameActive(
      localMatchId: localMatchId,
      mode: mode,
      opponentType: opponentType,
      wordChain: wordChain ?? this.wordChain,
      wordScores: wordScores ?? this.wordScores,
      wordOwners: wordOwners ?? this.wordOwners,
      score: score ?? this.score,
      streak: streak ?? this.streak,
      turnTimeRemaining: turnTimeRemaining ?? this.turnTimeRemaining,
      nextStartLetter:
          nextStartLetter == _sentinel
              ? this.nextStartLetter
              : nextStartLetter as String?,
      linkPosition: linkPosition,
      hintWord: hintWord == _sentinel ? this.hintWord : hintWord as String?,
      guestHintUsesLeft: guestHintUsesLeft ?? this.guestHintUsesLeft,
      continueUsed: continueUsed ?? this.continueUsed,
      livesRemaining: livesRemaining ?? this.livesRemaining,
      lastMistakeReason:
          lastMistakeReason == _sentinel
              ? this.lastMistakeReason
              : lastMistakeReason as String?,
      lastMistakeWord:
          lastMistakeWord == _sentinel
              ? this.lastMistakeWord
              : lastMistakeWord as String?,
      isMyTurn: isMyTurn ?? this.isMyTurn,
      myPlayerId: myPlayerId,
      opponentId: opponentId,
      opponentUsername: opponentUsername,
      opponentScore: opponentScore ?? this.opponentScore,
      opponentContinueWindowActive:
          opponentContinueWindowActive ?? this.opponentContinueWindowActive,
      opponentContinueWindowRemaining:
          opponentContinueWindowRemaining ??
          this.opponentContinueWindowRemaining,
      opponentLossReason: opponentLossReason ?? this.opponentLossReason,
      opponentDisconnected: opponentDisconnected ?? this.opponentDisconnected,
      powerupCounts: powerupCounts ?? this.powerupCounts,
      usedPowerups: usedPowerups ?? this.usedPowerups,
      shieldActive: shieldActive ?? this.shieldActive,
      powerupNotice: powerupNotice ?? this.powerupNotice,
      powerupNoticeSeq:
          powerupNotice != null ? powerupNoticeSeq + 1 : powerupNoticeSeq,
      coinBalance: coinBalance ?? this.coinBalance,
      myPremium: myPremium,
      opponentPremium: opponentPremium,
      myAvatarId: myAvatarId,
      opponentAvatarId: opponentAvatarId,
      myRating: myRating,
      opponentRating: opponentRating,
      opponentIsAi: opponentIsAi,
      tauntId: taunt ?? tauntId,
      tauntText: tauntText ?? this.tauntText,
      tauntFromMe: tauntFromMe ?? this.tauntFromMe,
      tauntSeq: taunt != null ? tauntSeq + 1 : tauntSeq,
    );
  }

  bool get isMultiplayer => opponentType == 'multiplayer';

  bool get isVsAI => opponentType.startsWith('ai_');

  @override
  List<Object?> get props => [
    localMatchId,
    mode,
    opponentType,
    wordChain,
    wordScores,
    wordOwners,
    score,
    streak,
    turnTimeRemaining,
    nextStartLetter,
    linkPosition,
    hintWord,
    guestHintUsesLeft,
    continueUsed,
    livesRemaining,
    lastMistakeReason,
    lastMistakeWord,
    isMyTurn,
    myPlayerId,
    opponentId,
    opponentUsername,
    opponentScore,
    opponentContinueWindowActive,
    opponentContinueWindowRemaining,
    opponentLossReason,
    opponentDisconnected,
    powerupCounts,
    usedPowerups,
    shieldActive,
    powerupNoticeSeq,
    coinBalance,
    myPremium,
    opponentPremium,
    myAvatarId,
    opponentAvatarId,
    myRating,
    opponentRating,
    opponentIsAi,
    tauntSeq,
  ];
}

class GameOver extends GameState {
  final int localMatchId;
  final String mode;
  final String
  reason; // invalid_word | timeout | ended_by_user | game_over | opponent_disconnected
  final String? rejectedWord;
  final String?
  rejectionReason; // not_in_dictionary | wrong_letter | already_used | too_short
  final int score;
  final int chainLength;
  final List<String> wordChain;
  final bool canContinue;
  final int continueTimeRemaining;
  final bool isSaved;
  final String? winnerId; // null = solo; player UUID for multiplayer
  // True multiplayer only: set from `winner == myPlayerId` on game_over. Null
  // while the match is still undecided (my loss_event, continue window open).
  final bool? iWon;
  final int opponentScore;
  final String?
  opponentType; // solo | ai_easy | ai_medium | ai_hard | multiplayer
  // 1v1 entry fee paid for this match (0 vs AI / solo) and the net coin change
  // after the payout (+fee for the winner, -fee for the loser, 0 on a draw).
  final int entryFee;
  final int coinsNet;
  // 1v1 only: the premium avatars both players had at game_start (see
  // GameActive), so the result screen shows the same discs as the match did.
  final String? myAvatarId;
  final String? opponentAvatarId;
  // 1v1 only: the opponent was the AI fallback (a game with no «جام»).
  final bool opponentIsAi;
  // 1v1 only: my «جام» change, from the server's `rating_update` that follows
  // `game_over` (null until it arrives — and forever for a draw, an AI game or
  // a failed rating write). [ratingPairCap]: the pair already played its three
  // rated games today, so nothing moved.
  final RatingChange? rating;
  final bool ratingPairCap;

  /// The run's link position (a Daily variant; 1 otherwise).
  final int linkPosition;

  const GameOver({
    required this.localMatchId,
    required this.mode,
    required this.reason,
    this.rejectedWord,
    this.rejectionReason,
    required this.score,
    required this.chainLength,
    required this.wordChain,
    required this.canContinue,
    required this.continueTimeRemaining,
    required this.isSaved,
    this.winnerId,
    this.iWon,
    this.opponentScore = 0,
    this.opponentType,
    this.entryFee = 0,
    this.coinsNet = 0,
    this.myAvatarId,
    this.opponentAvatarId,
    this.opponentIsAi = false,
    this.rating,
    this.ratingPairCap = false,
    this.linkPosition = 1,
  });

  GameOver copyWith({
    int? continueTimeRemaining,
    bool? isSaved,
    RatingChange? rating,
    bool? ratingPairCap,
  }) {
    return GameOver(
      localMatchId: localMatchId,
      mode: mode,
      reason: reason,
      rejectedWord: rejectedWord,
      rejectionReason: rejectionReason,
      score: score,
      chainLength: chainLength,
      wordChain: wordChain,
      canContinue: canContinue,
      continueTimeRemaining:
          continueTimeRemaining ?? this.continueTimeRemaining,
      isSaved: isSaved ?? this.isSaved,
      winnerId: winnerId,
      iWon: iWon,
      opponentScore: opponentScore,
      opponentType: opponentType,
      entryFee: entryFee,
      coinsNet: coinsNet,
      myAvatarId: myAvatarId,
      opponentAvatarId: opponentAvatarId,
      opponentIsAi: opponentIsAi,
      rating: rating ?? this.rating,
      ratingPairCap: ratingPairCap ?? this.ratingPairCap,
      linkPosition: linkPosition,
    );
  }

  bool get isMultiplayer =>
      winnerId != null ||
      opponentScore > 0 ||
      (opponentType != null && opponentType!.startsWith('ai_'));

  @override
  List<Object?> get props => [
    localMatchId,
    mode,
    reason,
    rejectedWord,
    rejectionReason,
    score,
    chainLength,
    wordChain,
    canContinue,
    continueTimeRemaining,
    isSaved,
    winnerId,
    iWon,
    opponentScore,
    opponentType,
    entryFee,
    coinsNet,
    myAvatarId,
    opponentAvatarId,
    opponentIsAi,
    rating,
    ratingPairCap,
    linkPosition,
  ];
}

class GameError extends GameState {
  final String message;

  /// The match was cancelled because this player couldn't pay the entry fee.
  final bool insufficientCoins;

  /// The server cancelled a room whose second player never came
  /// (`match_cancelled` / `opponent_unavailable`); the waiting screen shows it
  /// as its timeout state.
  final bool opponentUnavailable;

  /// Heading of the error screen; null falls back to a generic one.
  final String? title;

  /// The outcome is good news for this player (a tournament walkover win): the
  /// error screen shows the happy mascot instead of the sad one.
  final bool positive;

  const GameError(
    this.message, {
    this.insufficientCoins = false,
    this.opponentUnavailable = false,
    this.title,
    this.positive = false,
  });

  @override
  List<Object?> get props => [
    message,
    insufficientCoins,
    opponentUnavailable,
    title,
    positive,
  ];
}
