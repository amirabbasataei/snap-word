import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/core/database/app_database.dart';
import 'package:wordchain/core/network/dio_client.dart';
import 'package:wordchain/core/services/ai_opponent.dart';
import 'package:wordchain/core/services/analytics_service.dart';
import 'package:wordchain/core/services/dictionary_service.dart';
import 'package:wordchain/core/services/sync_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/features/game/bloc/game_event.dart';
import 'package:wordchain/features/game/bloc/game_state.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/data/rating_change.dart';
import 'package:wordchain/features/game/data/game_repository.dart';
import 'package:wordchain/features/game/data/score_trace.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/utils/platform_features.dart';

export 'game_event.dart';
export 'game_state.dart';

class GameBloc extends Bloc<GameEvent, GameState> {
  final GameRepository _gameRepository;
  final DictionaryService _dictionaryService;
  final StatsDao _statsDao;
  final SyncService _syncService;
  final SharedPreferences _prefs;
  final WebSocketService _wsService;
  final Logger _log = Logger();

  Timer? _turnTimer;
  Timer? _continueTimer;
  Timer? _opponentContinueTimer;
  Timer? _aiTimer;
  StreamSubscription<WebSocketEvent>? _wsSub;
  DateTime? _turnStartTime;
  int _timeLimitSec = GameConstants.classicTurnTimerSec;

  /// The letter position that links words in this solo/vs-AI run: 1, or a
  /// harder Daily variant's 2/3. Multiplayer is always 1.
  int _linkPosition = 1;

  AIDifficultyConfig _aiDifficulty = aiDifficulties['easy']!;

  // Multiplayer session state (reset on each GameStarted)
  bool _isMultiplayer = false;
  String _myPlayerId = '';
  // Multiplayer state at the moment I lost, restored if my continue is accepted
  // (the bloc is in GameOver by then, so the WS handlers can't read it).
  GameActive? _activeBeforeLoss;
  // The server's last `word_rejected` (it names the word; the following
  // `loss_event` does not), kept so my own loss can show — and offer to report —
  // the word that was refused.
  ({String word, String reason, String playerId})? _lastWsRejection;
  bool _wsConnected = false;
  // Owned power-up inventory (authenticated only), kept in step with the
  // server so rebuilt GameActive states (game start / continue) carry it.
  Map<String, int> _powerupCounts = const {};

  // Analytics: one game_start/game_end pair per match (end is guarded because
  // several paths — loss, forfeit, server game_over — can reach the result).
  final Stopwatch _gameWatch = Stopwatch();
  bool _endTracked = true;
  String _trackedOpponent = 'solo';

  // Reports entry-fee charges / payouts so the app-wide coin balance follows.
  final void Function(int delta)? _onCoinsChanged;
  int _entryFee = 0;

  /// A tournament duel: no continue offer, a loss is final.
  bool _tournament = false;

  /// When a tournament duel's round window closes (the higher score then wins),
  /// from the server's remaining time at `game_start`; null outside the tournament.
  DateTime? _tournamentEndsAt;
  DateTime? get tournamentEndsAt => _tournamentEndsAt;

  /// Coins this player paid to enter the running online match (0 for solo,
  /// vs-AI and matches against the AI fallback).
  int get entryFee => _entryFee;

  GameBloc({
    required GameRepository gameRepository,
    required DictionaryService dictionaryService,
    required StatsDao statsDao,
    required SyncService syncService,
    required SharedPreferences prefs,
    required WebSocketService wsService,
    void Function(int delta)? onCoinsChanged,
  }) : _onCoinsChanged = onCoinsChanged,
       _gameRepository = gameRepository,
       _dictionaryService = dictionaryService,
       _statsDao = statsDao,
       _syncService = syncService,
       _prefs = prefs,
       _wsService = wsService,
       super(const GameInitial()) {
    on<GameStarted>(_onGameStarted);
    on<WordSubmitted>(_onWordSubmitted);
    on<HintRequested>((_, _) => add(const PowerupRequested('hint')));
    on<PowerupRequested>(_onPowerupRequested);
    on<TauntSent>(_onTauntSent);
    on<MessageSent>(_onMessageSent);
    on<GamePaused>(_onGamePaused);
    on<GameResumed>(_onGameResumed);
    on<GameEnded>(_onGameEnded);
    on<ContinueRequested>(_onContinueRequested);
    on<AcceptDefeat>(_onAcceptDefeat);
    on<GameTimerTicked>(_onTimerTicked);
    on<ContinueTimerTicked>(_onContinueTimerTicked);
    on<OpponentContinueTimerTicked>(_onOpponentContinueTimerTicked);
    on<AITurnStarted>(_onAITurnStarted);
    on<WsEventReceived>(_onWsEventReceived);
  }

  bool get _isGuest => _prefs.getString('jwt_access_token') == null;

  bool _isVsAI(GameActive state) => isVsAI(state.opponentType);

  @override
  Future<void> close() async {
    _turnTimer?.cancel();
    _continueTimer?.cancel();
    _opponentContinueTimer?.cancel();
    _aiTimer?.cancel();
    await _wsSub?.cancel();
    if (_wsConnected) {
      _wsService.disconnect();
      _wsConnected = false;
    }
    return super.close();
  }

  // ---------------------------------------------------------------------------
  // Timers (solo/AI only)
  // ---------------------------------------------------------------------------

  void _startTurnTimer() {
    _turnTimer?.cancel();
    _turnTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => add(const GameTimerTicked()),
    );
  }

  void _stopTurnTimer() {
    _turnTimer?.cancel();
    _turnTimer = null;
  }

  void _startContinueTimer() {
    _continueTimer?.cancel();
    _continueTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => add(const ContinueTimerTicked()),
    );
  }

  void _stopContinueTimer() {
    _continueTimer?.cancel();
    _continueTimer = null;
  }

  void _startOpponentContinueTimer() {
    _opponentContinueTimer?.cancel();
    _opponentContinueTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => add(const OpponentContinueTimerTicked()),
    );
  }

  void _stopOpponentContinueTimer() {
    _opponentContinueTimer?.cancel();
    _opponentContinueTimer = null;
  }

  // ---------------------------------------------------------------------------
  // GameStarted
  // ---------------------------------------------------------------------------

  Future<void> _onGameStarted(
    GameStarted event,
    Emitter<GameState> emit,
  ) async {
    emit(const GameLoading());

    _isMultiplayer = event.roomId != null;
    _tournament = event.tournament;
    _myPlayerId = event.myPlayerId ?? '';
    _linkPosition = 1;
    _powerupCounts = _isGuest ? const {} : await _loadPowerupCounts();

    if (_isMultiplayer) {
      _connectMultiplayerWs(event.roomId!);
      // State stays GameLoading until 'game_start' WS event arrives
      return;
    }

    // --- Solo / AI path ---
    try {
      int localMatchId;
      String mode;
      String opponentType;
      List<String> wordChain;
      int score;
      String? startLetter;

      if (event.resumeMatchId != null) {
        final match = await _gameRepository.getMatchById(event.resumeMatchId!);
        if (match == null) {
          emit(const GameError(resumeMatchNotFoundMessage));
          return;
        }
        localMatchId = match.id;
        mode = match.mode;
        opponentType = match.opponentType;
        _linkPosition = mode == 'daily' ? match.linkPosition : 1;
        startLetter = match.startLetter;
        wordChain = List<String>.from(jsonDecode(match.wordChain) as List);
        // The match row only learns its score when the game ends, so a
        // resumed run restarted from 0. The score trace holds every turn's
        // time and streak, so the score before the interruption is restored
        // from it — which also keeps the Daily upload's score equal to what
        // the server recomputes. Without a matching trace (a run from before
        // the trace existed) it stays as it was.
        final trace = ScoreTrace.parse(match.scoreTrace);
        score =
            match.opponentType == 'solo' && trace.covers(wordChain)
                ? scoreFromTrace(
                  wordChain,
                  trace,
                  timeLimitSec: GameConstants.turnTimerSecFor(
                    mode,
                    _linkPosition,
                  ),
                )
                : match.score;
      } else {
        mode = event.mode;
        opponentType = event.opponentType;
        wordChain = [];
        score = 0;
        startLetter = event.startLetter;
        _linkPosition =
            mode == 'daily' &&
                    GameConstants.dailyVariants.contains(event.linkPosition)
                ? event.linkPosition
                : 1;
        localMatchId = await _gameRepository.startLocalGame(
          mode,
          opponentType,
          linkPosition: _linkPosition,
          startLetter: mode == 'daily' ? startLetter : null,
        );
      }

      final vsAI = isVsAI(opponentType);
      if (vsAI) {
        _aiDifficulty =
            aiDifficulties[resolveAIDifficulty(opponentType)] ??
            aiDifficulties['easy']!;
      }

      _timeLimitSec = GameConstants.turnTimerSecFor(mode, _linkPosition);
      _turnStartTime = DateTime.now();

      final difficultyLabel =
          vsAI
              ? resolveAIDifficulty(opponentType)[0].toUpperCase() +
                  resolveAIDifficulty(opponentType).substring(1)
              : '';

      emit(
        GameActive(
          localMatchId: localMatchId,
          mode: mode,
          opponentType: opponentType,
          wordChain: wordChain,
          wordScores: const [],
          score: score,
          streak: 0,
          turnTimeRemaining: _timeLimitSec,
          nextStartLetter:
              wordChain.isNotEmpty
                  ? wordChain.last[wordChain.last.length - 1]
                  : startLetter,
          linkPosition: _linkPosition,
          guestHintUsesLeft:
              _isGuest ? GameConstants.guestHintUsesPerSession : 999,
          continueUsed: false,
          powerupCounts: _powerupCounts,
          livesRemaining: opponentType == 'solo' ? GameConstants.soloLives : 0,
          isMyTurn: true,
          myPlayerId: vsAI ? 'player' : null,
          opponentId: vsAI ? 'ai' : null,
          opponentUsername: vsAI ? 'AI ($difficultyLabel)' : null,
          opponentScore: 0,
          wordOwners:
              vsAI
                  ? List<String?>.filled(wordChain.length, 'player')
                  : const [],
        ),
      );

      _startTurnTimer();
      _trackGameStart(mode, opponentType, resumed: event.resumeMatchId != null);
    } catch (e) {
      _log.e('GameStarted failed', error: e);
      emit(const GameError(gameStartFailedMessage));
    }
  }

  void _connectMultiplayerWs(String roomId) {
    final token = _prefs.getString('jwt_access_token') ?? '';
    final wsHost = DioClient.baseUrl.replaceFirst('http', 'ws');
    final uri =
        token.isNotEmpty
            ? '$wsHost/api/v1/ws/game/$roomId?token=$token'
            : '$wsHost/api/v1/ws/game/$roomId';

    _wsSub?.cancel();
    _wsService.connect(uri);
    _wsConnected = true;
    _wsSub = _wsService.events.listen(
      (e) => add(WsEventReceived(e.type, e.data)),
    );
  }

  // ---------------------------------------------------------------------------
  // WordSubmitted
  // ---------------------------------------------------------------------------

  Future<void> _onWordSubmitted(
    WordSubmitted event,
    Emitter<GameState> emit,
  ) async {
    final active = state;
    if (active is! GameActive) return;

    final word = event.word.trim().toLowerCase();

    if (_isMultiplayer) {
      // Server handles all validation and state updates
      _wsService.send({'type': 'submit_word', 'word': word});
      return;
    }

    _stopTurnTimer();

    // Validation order matches CLAUDE.md rules
    String? rejectionReason;

    if (word.length < GameConstants.minWordLength) {
      rejectionReason = 'too_short';
    } else if (!DictionaryService.hasValidChars(word)) {
      rejectionReason = 'invalid_characters';
    } else if (active.nextStartLetter != null &&
        DictionaryService.letterAt(word, active.linkPosition) !=
            active.nextStartLetter) {
      // The link is the first letter, or a Daily variant's 2nd/3rd one (a
      // word too short to have it cannot link).
      rejectionReason = 'wrong_letter';
    } else if (await _gameRepository.isWordUsed(active.localMatchId, word)) {
      rejectionReason = 'already_used';
    } else if (!_dictionaryService.isValid(word)) {
      rejectionReason = 'not_in_dictionary';
    }

    if (rejectionReason != null) {
      if (active.shieldActive) {
        _consumeShield(active, emit);
        return;
      }
      if (active.opponentType == 'solo' &&
          (active.mode == 'classic' || active.mode == 'daily') &&
          active.livesRemaining > 1) {
        // Lives (solo/daily only, Phase 17 — see REDESIGN_PLAN.md §1
        // decision 1) — a mistake costs a life instead of ending the match
        // while lives remain; the chain is unaffected. There is no word
        // limit — the run ends when the lives are gone.
        _turnStartTime = DateTime.now();
        _startTurnTimer();
        emit(
          active.copyWith(
            livesRemaining: active.livesRemaining - 1,
            streak: 0, // a mistake ends the match streak
            turnTimeRemaining: _timeLimitSec,
            lastMistakeReason: rejectionReason,
            lastMistakeWord: word,
          ),
        );
        return;
      }
      await _handleGameOver(
        emit: emit,
        active: active,
        reason: 'invalid_word',
        rejectedWord: word,
        rejectionReason: rejectionReason,
      );
      return;
    }

    // Whole milliseconds: the same integer is scored here and uploaded in the
    // Daily trace, so the server recomputes the identical number.
    final responseMs =
        _turnStartTime != null
            ? DateTime.now().difference(_turnStartTime!).inMilliseconds
            : _timeLimitSec * 1000;

    final turnScore = calculateScore(
      word,
      responseMs / 1000.0,
      active.streak,
      _timeLimitSec.toDouble(),
    );

    final newChain = [...active.wordChain, word];
    final newScores = [...active.wordScores, turnScore];
    final newOwners =
        _isVsAI(active) ? [...active.wordOwners, 'player'] : active.wordOwners;

    await _gameRepository.recordAcceptedWord(
      active.localMatchId,
      newChain,
      responseMs: responseMs,
      streak: active.streak,
    );

    if (_isVsAI(active)) {
      // Switch to AI turn — restart turn timer so match timer keeps ticking
      emit(
        active.copyWith(
          wordChain: newChain,
          wordScores: newScores,
          wordOwners: newOwners,
          score: active.score + turnScore,
          streak: active.streak + 1,
          turnTimeRemaining: _timeLimitSec,
          nextStartLetter: word[word.length - 1],
          hintWord: null,
          isMyTurn: false,
        ),
      );
      _turnStartTime = DateTime.now();
      _startTurnTimer();
      _scheduleAITurn();
      return;
    }

    _turnStartTime = DateTime.now();
    _startTurnTimer();

    emit(
      active.copyWith(
        wordChain: newChain,
        wordScores: newScores,
        score: active.score + turnScore,
        streak: active.streak + 1,
        turnTimeRemaining: _timeLimitSec,
        nextStartLetter: word[word.length - 1],
        hintWord: null,
        lastMistakeReason: null,
        lastMistakeWord: null,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Power-ups
  // ---------------------------------------------------------------------------

  Future<Map<String, int>> _loadPowerupCounts() async {
    try {
      return await _gameRepository.getPowerupCounts();
    } catch (e) {
      _log.w('Powerup cache read failed: $e');
      return const {};
    }
  }

  bool _paused = false;
  DateTime? _pausedAt;

  void _onGamePaused(GamePaused event, Emitter<GameState> emit) {
    if (_isMultiplayer || _paused || state is! GameActive) return;
    _paused = true;
    _pausedAt = DateTime.now();
    _stopTurnTimer();
    _aiTimer?.cancel();
  }

  void _onGameResumed(GameResumed event, Emitter<GameState> emit) {
    if (!_paused) return;
    _paused = false;
    final active = state;
    if (active is! GameActive) return;
    // Keep the speed bonus fair: the pause doesn't count as thinking time.
    if (_turnStartTime != null && _pausedAt != null) {
      _turnStartTime = _turnStartTime!.add(
        DateTime.now().difference(_pausedAt!),
      );
    }
    _startTurnTimer();
    if (_isVsAI(active) && !active.isMyTurn) _scheduleAITurn();
  }

  /// Whether [type] may be used right now — the same rules the tiles use.
  static bool canUsePowerup(GameActive g, String type) {
    if (g.usedPowerups.contains(type) &&
        (g.isMultiplayer || g.mode == 'daily' || type == 'shield')) {
      return false;
    }
    switch (type) {
      case 'hint':
        return g.isMyTurn;
      case 'extra_time':
        return g.isMyTurn;
      case 'shield':
        return !g.shieldActive;
    }
    return false;
  }

  GameActive _withNotice(GameActive g, String notice) =>
      g.copyWith(powerupNotice: notice);

  void _onTauntSent(TauntSent event, Emitter<GameState> emit) {
    final active = state;
    if (active is! GameActive || !_isMultiplayer) return;
    if (event.tauntId.isEmpty) return;
    // The server owns the catalogue: it ignores unknown ids, re-checks the
    // subscription and answers with `taunt` (echoed to both players) or
    // `taunt_rejected`.
    _wsService.send({'type': 'send_taunt', 'taunt': event.tauntId});
  }

  void _onMessageSent(MessageSent event, Emitter<GameState> emit) {
    final active = state;
    if (active is! GameActive || !_isMultiplayer) return;
    final text = event.text.trim();
    if (text.isEmpty ||
        text.runes.length > GameConstants.customMessageMaxRunes) {
      return;
    }
    _wsService.send({'type': 'send_message', 'text': text});
  }

  Future<void> _onPowerupRequested(
    PowerupRequested event,
    Emitter<GameState> emit,
  ) async {
    final active = state;
    if (active is! GameActive) return;
    final type = event.type;
    if (!canUsePowerup(active, type)) return;

    if (_isGuest) {
      // Guests only get the free hint allowance; everything else is a soft upsell.
      if (type != 'hint') {
        emit(_withNotice(active, 'برای استفاده از این آیتم ثبت‌نام کن'));
        return;
      }
      if (active.guestHintUsesLeft <= 0) {
        emit(
          _withNotice(
            active,
            'راهنمای رایگانت تموم شد. برای بیشتر، ثبت‌نام کن',
          ),
        );
        return;
      }
    }

    if (_isMultiplayer) {
      // Server is the authority: it deducts, applies, and answers with
      // powerup_used / powerup_rejected (handled in the WS handlers).
      _wsService.send({'type': 'use_powerup', 'powerup': type});
      return;
    }

    // Solo / vs-AI: effect is local, payment (authenticated) is server-first.
    String? hint;
    if (type == 'hint') {
      final suggestions = _dictionaryService.suggestWords(
        active.nextStartLetter ?? 'a',
        exclude: active.wordChain.toSet(),
        position: active.linkPosition,
      );
      if (suggestions.isEmpty) {
        emit(_withNotice(active, 'کلمهٔ پیشنهادی پیدا نشد'));
        return;
      }
      hint = suggestions[Random().nextInt(suggestions.length)];
    }

    var counts = active.powerupCounts;
    int? coins;
    if (!_isGuest) {
      try {
        final result = await _gameRepository.usePowerup(type);
        counts = {...counts, type: result.remaining};
        _powerupCounts = counts;
        coins = result.coins;
      } on PowerupUnavailableException {
        final now = state;
        if (now is GameActive) {
          emit(_withNotice(now, 'موجودی یا سکهٔ کافی نداری'));
        }
        return;
      } catch (e) {
        _log.w('usePowerup failed: $e');
        final now = state;
        if (now is GameActive) {
          emit(_withNotice(now, 'وصل نشد، دوباره امتحان کن'));
        }
        return;
      }
    }

    final cur = state;
    if (cur is! GameActive) {
      return; // game ended while the request was in flight
    }
    trackEvent(AnalyticsEvent.powerupUsed, {'powerup': type});

    switch (type) {
      case 'hint':
        emit(
          cur.copyWith(
            hintWord: hint,
            usedPowerups: {...cur.usedPowerups, 'hint'},
            guestHintUsesLeft:
                _isGuest
                    ? max(0, cur.guestHintUsesLeft - 1)
                    : cur.guestHintUsesLeft,
            powerupCounts: counts,
            coinBalance: coins,
          ),
        );
      case 'extra_time':
        emit(
          cur.copyWith(
            usedPowerups: {...cur.usedPowerups, 'extra_time'},
            turnTimeRemaining:
                cur.turnTimeRemaining + GameConstants.extraTimeBonusSec,
            powerupCounts: counts,
            coinBalance: coins,
            powerupNotice:
                '+${GameConstants.extraTimeBonusSec} ثانیه وقت اضافه',
          ),
        );
      case 'shield':
        emit(
          cur.copyWith(
            shieldActive: true,
            usedPowerups: {...cur.usedPowerups, 'shield'},
            powerupCounts: counts,
            coinBalance: coins,
            powerupNotice: 'سپر روشن شد، اولین اشتباهت حساب نمی‌شه',
          ),
        );
    }
  }

  /// Shield absorbs a solo/AI mistake: the turn restarts, no life or game lost.
  void _consumeShield(GameActive active, Emitter<GameState> emit) {
    _turnStartTime = DateTime.now();
    _startTurnTimer();
    emit(
      active.copyWith(
        shieldActive: false,
        // The shield saves the match, not the streak (same rule as ws.Room).
        streak: 0,
        turnTimeRemaining: _timeLimitSec,
        powerupNotice: 'سپر اشتباهت رو خنثی کرد',
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // AI opponent (offline VS AI)
  // ---------------------------------------------------------------------------

  void _scheduleAITurn() {
    _aiTimer?.cancel();
    _aiTimer = Timer(
      Duration(milliseconds: _aiDifficulty.delayMs),
      () => add(const AITurnStarted()),
    );
  }

  Future<void> _onAITurnStarted(
    AITurnStarted event,
    Emitter<GameState> emit,
  ) async {
    final active = state;
    if (active is! GameActive) return;
    if (active.isMyTurn) return;
    if (!_isVsAI(active)) return;

    _stopTurnTimer();

    final usedWords = <String>{};
    for (final w in active.wordChain) {
      usedWords.add(w.toLowerCase());
    }

    final rng = Random();
    final shouldMistake = rng.nextDouble() < _aiDifficulty.mistakeRate;

    if (shouldMistake) {
      await _handleAILoss(
        emit: emit,
        active: active,
        reason: 'invalid_word',
        rejectedWord: '???',
      );
      return;
    }

    final startLetter = active.nextStartLetter;
    final aiWord = selectAIWord(
      letter: startLetter,
      usedWords: usedWords,
      dictionary: _dictionaryService,
      difficulty: _aiDifficulty,
    );

    if (aiWord == null) {
      await _handleAILoss(emit: emit, active: active, reason: 'no_words');
      return;
    }

    // Validate AI word (safety check)
    if (await _gameRepository.isWordUsed(active.localMatchId, aiWord)) {
      await _handleAILoss(
        emit: emit,
        active: active,
        reason: 'invalid_word',
        rejectedWord: aiWord,
      );
      return;
    }

    // Calculate AI score
    final turnScore = calculateScore(
      aiWord,
      _aiDifficulty.delayMs / 1000.0,
      0,
      _timeLimitSec.toDouble(),
    );

    final newChain = [...active.wordChain, aiWord];
    final newOwners = [...active.wordOwners, 'ai'];

    await _gameRepository.recordAcceptedWord(active.localMatchId, newChain);

    // Switch back to player
    _turnStartTime = DateTime.now();
    _startTurnTimer();

    emit(
      active.copyWith(
        wordChain: newChain,
        wordOwners: newOwners,
        opponentScore: active.opponentScore + turnScore,
        turnTimeRemaining: _timeLimitSec,
        nextStartLetter: aiWord[aiWord.length - 1],
        isMyTurn: true,
      ),
    );
  }

  Future<void> _handleAILoss({
    required Emitter<GameState> emit,
    required GameActive active,
    required String reason,
    String? rejectedWord,
  }) async {
    _aiTimer?.cancel();
    _stopContinueTimer();

    await _finalizeGame(
      emit: emit,
      localMatchId: active.localMatchId,
      mode: active.mode,
      reason: reason == 'timeout' ? 'timeout' : 'invalid_word',
      score: active.score,
      wordChain: active.wordChain,
      canContinue: false,
      opponentScore: active.opponentScore,
      opponentType: active.opponentType,
    );
  }

  // ---------------------------------------------------------------------------
  // Timer ticks (solo/AI)
  // ---------------------------------------------------------------------------

  Future<void> _onTimerTicked(
    GameTimerTicked event,
    Emitter<GameState> emit,
  ) async {
    final active = state;
    if (active is! GameActive) return;

    final vsAI = _isVsAI(active);
    final newTurnTime = active.turnTimeRemaining - 1;
    if (newTurnTime <= 0) {
      _stopTurnTimer();
      if (vsAI && !active.isMyTurn) {
        await _handleAILoss(emit: emit, active: active, reason: 'timeout');
        return;
      }
      if (active.shieldActive) {
        _consumeShield(active, emit);
        return;
      }
      if (active.opponentType == 'solo' &&
          (active.mode == 'classic' || active.mode == 'daily') &&
          active.livesRemaining > 1) {
        _turnStartTime = DateTime.now();
        _startTurnTimer();
        emit(
          active.copyWith(
            livesRemaining: active.livesRemaining - 1,
            streak: 0, // a mistake ends the match streak
            turnTimeRemaining: _timeLimitSec,
            lastMistakeReason: 'timeout',
            lastMistakeWord: null,
          ),
        );
        return;
      }
      await _handleGameOver(
        emit: emit,
        active: active,
        reason: 'timeout',
        rejectedWord: null,
        rejectionReason: null,
      );
      return;
    }

    emit(active.copyWith(turnTimeRemaining: newTurnTime));
  }

  // ---------------------------------------------------------------------------
  // GameEnded (user taps end game)
  // ---------------------------------------------------------------------------

  Future<void> _onGameEnded(GameEnded event, Emitter<GameState> emit) async {
    final active = state;
    // Already over (e.g. the server's game_over arrived first): nothing to
    // forfeit, and a second tap can't send twice.
    if (active is! GameActive) return;

    _stopTurnTimer();
    _aiTimer?.cancel();
    // Leaving an online match loses it: tell the server before finalising.
    if (_isMultiplayer) _wsService.send({'type': 'forfeit'});
    await _finalizeGame(
      emit: emit,
      localMatchId: active.localMatchId,
      mode: active.mode,
      reason: 'ended_by_user',
      score: active.score,
      wordChain: active.wordChain,
      canContinue: false,
      opponentScore: active.opponentScore,
      iWon: _isMultiplayer ? false : null,
    );
  }

  // ---------------------------------------------------------------------------
  // ContinueRequested
  // ---------------------------------------------------------------------------

  Future<void> _onContinueRequested(
    ContinueRequested event,
    Emitter<GameState> emit,
  ) async {
    final over = state;
    if (over is! GameOver || !over.canContinue) return;

    _stopContinueTimer();
    trackEvent(AnalyticsEvent.continueUsed, {'method': event.method});

    if (_isMultiplayer) {
      _wsService.send({'type': 'continue', 'method': event.method});
      // State will be updated by WS event (continue_decision)
      return;
    }

    _timeLimitSec = GameConstants.classicTurnTimerSec;
    _turnStartTime = DateTime.now();

    final opponentType = over.opponentType ?? 'solo';
    final vsAI = isVsAI(opponentType);
    if (vsAI) {
      _aiDifficulty =
          aiDifficulties[resolveAIDifficulty(opponentType)] ??
          aiDifficulties['easy']!;
    }
    final difficultyLabel =
        vsAI
            ? resolveAIDifficulty(opponentType)[0].toUpperCase() +
                resolveAIDifficulty(opponentType).substring(1)
            : '';

    final chain = over.wordChain;
    emit(
      GameActive(
        localMatchId: over.localMatchId,
        mode: over.mode,
        opponentType: opponentType,
        wordChain: chain,
        wordScores: const [],
        score: over.score,
        streak: 0,
        turnTimeRemaining: _timeLimitSec,
        nextStartLetter:
            chain.isNotEmpty ? chain.last[chain.last.length - 1] : null,
        guestHintUsesLeft:
            _isGuest ? GameConstants.guestHintUsesPerSession : 999,
        continueUsed: true,
        powerupCounts: _powerupCounts,
        livesRemaining: opponentType == 'solo' ? GameConstants.soloLives : 0,
        isMyTurn: true,
        myPlayerId: vsAI ? 'player' : null,
        opponentId: vsAI ? 'ai' : null,
        opponentUsername: vsAI ? 'AI ($difficultyLabel)' : null,
        opponentScore: 0,
        wordOwners:
            vsAI ? List<String?>.filled(chain.length, 'player') : const [],
      ),
    );

    _startTurnTimer();
  }

  Future<void> _onAcceptDefeat(
    AcceptDefeat event,
    Emitter<GameState> emit,
  ) async {
    final over = state;
    if (over is! GameOver) return;

    _stopContinueTimer();

    if (_isMultiplayer) {
      _wsService.send({'type': 'continue', 'method': 'forfeit'});
    }

    await _saveAndEmitFinal(emit, over);
  }

  Future<void> _onContinueTimerTicked(
    ContinueTimerTicked event,
    Emitter<GameState> emit,
  ) async {
    final over = state;
    if (over is! GameOver || !over.canContinue) return;

    final newTime = over.continueTimeRemaining - 1;
    if (newTime <= 0) {
      _stopContinueTimer();
      await _saveAndEmitFinal(emit, over);
    } else {
      emit(over.copyWith(continueTimeRemaining: newTime));
    }
  }

  Future<void> _onOpponentContinueTimerTicked(
    OpponentContinueTimerTicked event,
    Emitter<GameState> emit,
  ) async {
    final active = state;
    if (active is! GameActive || !active.opponentContinueWindowActive) return;

    final newTime = active.opponentContinueWindowRemaining - 1;
    if (newTime <= 0) {
      _stopOpponentContinueTimer();
      emit(
        active.copyWith(
          opponentContinueWindowActive: false,
          opponentContinueWindowRemaining: 0,
        ),
      );
    } else {
      emit(active.copyWith(opponentContinueWindowRemaining: newTime));
    }
  }

  // ---------------------------------------------------------------------------
  // WebSocket event handler (multiplayer)
  // ---------------------------------------------------------------------------

  Future<void> _onWsEventReceived(
    WsEventReceived event,
    Emitter<GameState> emit,
  ) async {
    switch (event.type) {
      case 'game_start':
        _handleWsGameStart(event.data, emit);
      case 'word_accepted':
        _handleWsWordAccepted(event.data, emit);
      case 'word_rejected':
        _handleWsWordRejected(event.data, emit);
      case 'turn_change':
        _handleWsTurnChange(event.data, emit);
      case 'timer_update':
        _handleWsTimerUpdate(event.data, emit);
      case 'loss_event':
        await _handleWsLossEvent(event.data, emit);
      case 'continue_window':
        _handleWsContinueWindow(event.data, emit);
      case 'continue_decision':
        _handleWsContinueDecision(event.data, emit);
      case 'game_over':
        _handleWsGameOver(event.data, emit);
      case 'match_cancelled':
        _handleWsMatchCancelled(event.data, emit);
      case 'opponent_disconnected':
        _handleWsOpponentDisconnected(emit);
      case 'powerup_used':
        _handleWsPowerupUsed(event.data, emit);
      case 'powerup_rejected':
        _handleWsPowerupRejected(emit);
      case 'rating_update':
        _handleWsRatingUpdate(event.data, emit);
      case 'taunt':
        _handleWsTaunt(event.data, emit);
      case 'taunt_rejected':
        _handleWsTauntRejected(event.data, emit);
      default:
        break;
    }
  }

  static const _powerupNames = {
    'hint': 'راهنما',
    'extra_time': 'وقت بیشتر',
    'shield': 'سپر',
  };

  void _handleWsPowerupUsed(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    final active = state;
    if (active is! GameActive) return;

    final type = data['powerup'] as String? ?? '';
    final name = _powerupNames[type] ?? type;
    final mine = (data['by'] as String? ?? '') == _myPlayerId;

    if (!mine) {
      emit(_withNotice(active, 'حریف از $name استفاده کرد'));
      return;
    }

    // A second shield event for me is the shield firing, not another purchase.
    final shieldFired =
        type == 'shield' && active.usedPowerups.contains('shield');
    if (!shieldFired) trackEvent(AnalyticsEvent.powerupUsed, {'powerup': type});
    final remaining = data['remaining'] as int?;
    var counts = active.powerupCounts;
    if (remaining != null) {
      counts = {...counts, type: remaining};
      _powerupCounts = counts;
    }
    final hint = data['hint'] as String?;

    emit(
      active.copyWith(
        usedPowerups: {...active.usedPowerups, type},
        powerupCounts: counts,
        coinBalance: data['coins'] as int?,
        hintWord:
            type == 'hint' && hint != null && hint.isNotEmpty
                ? hint
                : active.hintWord,
        powerupNotice:
            shieldFired
                ? 'سپر اشتباهت رو خنثی کرد'
                : type == 'hint' && (hint == null || hint.isEmpty)
                ? 'کلمهٔ پیشنهادی پیدا نشد'
                : '$name فعال شد',
      ),
    );
  }

  void _handleWsTaunt(Map<String, dynamic> data, Emitter<GameState> emit) {
    final active = state;
    if (active is! GameActive) return;
    final id = data['taunt'] as String? ?? '';
    // The server sends the text with the id, so a taunt added after this
    // client last fetched the catalogue still shows.
    final text = data['text'] as String? ?? '';
    if (id.isEmpty || text.isEmpty) return;
    if (id == GameConstants.customMessageId &&
        !PlatformFeatures.typedMessages) {
      return;
    }
    emit(
      active.copyWith(
        taunt: id,
        tauntText: text,
        tauntFromMe: (data['player_id'] as String? ?? '') == _myPlayerId,
      ),
    );
  }

  void _handleWsTauntRejected(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    final active = state;
    if (active is! GameActive) return;
    final reason = data['reason'] as String? ?? '';
    emit(
      _withNotice(
        active,
        // One signal covers both the cooldown and the per-match cap.
        reason == 'rate_limited' ? tauntRuleText() : errorMessageFor(reason),
      ),
    );
  }

  void _handleWsPowerupRejected(Emitter<GameState> emit) {
    final active = state;
    if (active is! GameActive) return;
    emit(_withNotice(active, 'موجودی یا سکهٔ کافی نداری'));
  }

  void _handleWsGameStart(Map<String, dynamic> data, Emitter<GameState> emit) {
    _lastWsRejection = null;
    final gameState = data['state'] as Map<String, dynamic>? ?? data;
    // Backend contract (gameStartState in room.go): `players` is a plain
    // []string of user IDs, and the turn field is `current_turn` — not the
    // List<Map> with an id/username per player, or `current_player`, this
    // used to assume. The mismatched cast threw on every game_start (typed
    // 'String' is not a subtype of 'Map<String, dynamic>'), which silently
    // broke every multiplayer match before it could render; the current_turn
    // mismatch separately meant `isMyTurn` always fell back to true.
    // `usernames` (userID → username) names the human players; the AI
    // fallback is absent, so opponentUsername stays null and ZVersus shows
    // the generic "حریف" label.
    final players = (gameState['players'] as List<dynamic>?) ?? [];
    final mode = gameState['mode'] as String? ?? 'classic';
    _entryFee = gameState['entry_fee'] as int? ?? 0;
    final tournamentMs = gameState['tournament_remaining_ms'];
    _tournamentEndsAt =
        _tournament && tournamentMs is int && tournamentMs > 0
            ? DateTime.now().add(Duration(milliseconds: tournamentMs))
            : null;
    if (_entryFee > 0) _onCoinsChanged?.call(-_entryFee);
    final currentPlayer = gameState['current_turn'] as String? ?? '';

    _timeLimitSec = GameConstants.classicTurnTimerSec;

    final opponentId = players.cast<String>().firstWhere(
      (id) => id != _myPlayerId,
      orElse: () => '',
    );
    final premiumIds =
        ((gameState['premium'] as List<dynamic>?) ?? const []).cast<String>();
    final avatars = (gameState['avatars'] as Map<String, dynamic>?) ?? const {};
    _log.d(
      'game_start perks: premium=$premiumIds avatars=$avatars '
      'me=$_myPlayerId opponent=$opponentId',
    );
    // «جام» of the human players. The AI fallback has none, so an opponent
    // that is missing from a map that does hold mine is the AI.
    final ratings = (gameState['ratings'] as Map<String, dynamic>?) ?? const {};
    final myRating = (ratings[_myPlayerId] as num?)?.toInt();
    final opponentRating =
        opponentId.isEmpty ? null : (ratings[opponentId] as num?)?.toInt();
    final opponentIsAi =
        myRating != null &&
        opponentId.isNotEmpty &&
        !ratings.containsKey(opponentId);

    final usernames =
        (gameState['usernames'] as Map<String, dynamic>?) ?? const {};
    final opponentUsername =
        opponentId.isEmpty ? null : usernames[opponentId] as String?;

    emit(
      GameActive(
        localMatchId: -1,
        mode: mode,
        opponentType: 'multiplayer',
        opponentUsername:
            (opponentUsername?.isEmpty ?? true) ? null : opponentUsername,
        wordChain: const [],
        wordScores: const [],
        score: 0,
        streak: 0,
        turnTimeRemaining: _timeLimitSec,
        guestHintUsesLeft: 999,
        continueUsed: false,
        powerupCounts: _powerupCounts,
        isMyTurn: currentPlayer == _myPlayerId || currentPlayer.isEmpty,
        myPlayerId: _myPlayerId,
        opponentId: opponentId.isEmpty ? null : opponentId,
        myPremium: premiumIds.contains(_myPlayerId),
        opponentPremium:
            opponentId.isNotEmpty && premiumIds.contains(opponentId),
        myAvatarId: avatars[_myPlayerId] as String?,
        opponentAvatarId: avatars[opponentId] as String?,
        myRating: myRating,
        opponentRating: opponentRating,
        opponentIsAi: opponentIsAi,
      ),
    );
    _trackGameStart(mode, 'multiplayer');
  }

  void _handleWsWordAccepted(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    final active = state;
    if (active is! GameActive) return;

    final word = data['word'] as String? ?? '';
    final score = data['score'] as int? ?? 0;
    final nextLetter = (data['next_letter'] as String?) ?? '';
    final playerId = data['player_id'] as String? ?? '';

    final isMyWord = playerId == _myPlayerId;

    emit(
      active.copyWith(
        wordChain: [...active.wordChain, word],
        wordOwners: [...active.wordOwners, playerId],
        wordScores:
            isMyWord ? [...active.wordScores, score] : active.wordScores,
        score: isMyWord ? active.score + score : active.score,
        opponentScore:
            !isMyWord ? active.opponentScore + score : active.opponentScore,
        streak: isMyWord ? active.streak + 1 : 0,
        nextStartLetter: nextLetter.isNotEmpty ? nextLetter : null,
        isMyTurn: !isMyWord, // alternating turns
        turnTimeRemaining: _timeLimitSec,
      ),
    );
  }

  void _handleWsWordRejected(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    // word_rejected is followed by loss_event; remember what was refused.
    final reason = data['reason'] as String?;
    _log.d('word_rejected: $reason');
    _lastWsRejection = (
      word: data['word'] as String? ?? '',
      reason: reason ?? '',
      playerId: data['player_id'] as String? ?? '',
    );
  }

  void _handleWsTurnChange(Map<String, dynamic> data, Emitter<GameState> emit) {
    final active = state;
    if (active is! GameActive) return;

    final playerId = data['player_id'] as String? ?? '';
    emit(active.copyWith(isMyTurn: playerId == _myPlayerId));
  }

  void _handleWsTimerUpdate(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    final active = state;
    if (active is! GameActive) return;

    final remainingMs = data['remaining_ms'] as int? ?? 0;
    emit(active.copyWith(turnTimeRemaining: (remainingMs / 1000).ceil()));
  }

  Future<void> _handleWsLossEvent(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) async {
    final active = state;
    if (active is! GameActive) return;

    final playerId = data['player_id'] as String? ?? '';
    final reason = data['reason'] as String? ?? 'invalid_word';

    if (playerId == _myPlayerId) {
      // My loss — show continue prompt (Classic only)
      final canContinue =
          !_tournament && active.mode == 'classic' && !active.continueUsed;
      _activeBeforeLoss = active;
      final refused = _lastWsRejection;
      _lastWsRejection = null;
      final myRefusal =
          reason == 'invalid_word' &&
          refused != null &&
          refused.playerId == _myPlayerId &&
          refused.word.isNotEmpty;
      emit(
        GameOver(
          localMatchId: -1,
          mode: active.mode,
          reason: reason,
          rejectedWord: myRefusal ? refused.word : null,
          rejectionReason: myRefusal ? refused.reason : null,
          score: active.score,
          chainLength: active.wordChain.length,
          wordChain: active.wordChain,
          canContinue: canContinue,
          continueTimeRemaining: GameConstants.continueWindowSec,
          isSaved: false,
          opponentScore: active.opponentScore,
          myAvatarId: active.myAvatarId,
          opponentAvatarId: active.opponentAvatarId,
          opponentIsAi: active.opponentIsAi,
        ),
      );
      if (canContinue) _startContinueTimer();
    } else if (!_tournament) {
      // Opponent lost — show "Opponent deciding..." overlay (never in a tournament
      // duel: the server ends it at once)
      emit(
        active.copyWith(
          opponentContinueWindowActive: true,
          opponentContinueWindowRemaining: GameConstants.continueWindowSec,
          opponentLossReason: reason,
        ),
      );
      _startOpponentContinueTimer();
    }
  }

  void _handleWsContinueWindow(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    final active = state;
    if (active is! GameActive) return;

    final playerId = data['player_id'] as String? ?? '';
    if (playerId != _myPlayerId) {
      _stopOpponentContinueTimer();
      emit(
        active.copyWith(
          opponentContinueWindowActive: true,
          opponentContinueWindowRemaining: GameConstants.continueWindowSec,
        ),
      );
      _startOpponentContinueTimer();
    }
  }

  void _handleWsContinueDecision(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    final decision = data['decision'] as String? ?? 'forfeit';

    // My own continue was accepted: leave the game-over screen and resume.
    final playerId = data['player_id'] as String? ?? '';
    final before = _activeBeforeLoss;
    if (state is GameOver &&
        decision == 'continue' &&
        playerId == _myPlayerId &&
        before != null) {
      _activeBeforeLoss = null;
      _stopContinueTimer();
      emit(
        before.copyWith(
          continueUsed: true,
          isMyTurn: true,
          turnTimeRemaining: _timeLimitSec,
          opponentContinueWindowActive: false,
          opponentContinueWindowRemaining: 0,
        ),
      );
      return;
    }

    final active = state;
    if (active is! GameActive) return;

    _stopOpponentContinueTimer();

    if (decision == 'continue') {
      emit(
        active.copyWith(
          opponentContinueWindowActive: false,
          opponentContinueWindowRemaining: 0,
          continueUsed: true,
          isMyTurn: true,
        ),
      );
    }
    // If forfeit — game_over event will follow
  }

  void _handleWsGameOver(Map<String, dynamic> data, Emitter<GameState> emit) {
    final active = state is GameActive ? state as GameActive : null;
    // After a forfeit/expired continue the bloc is already in GameOver —
    // keep that chain rather than rebuilding the result with an empty one.
    final prevOver = state is GameOver ? state as GameOver : null;
    final scores = data['scores'] as Map<String, dynamic>? ?? {};
    final winner = data['winner'] as String?;

    final myScore =
        scores[_myPlayerId] as int? ?? (active?.score ?? prevOver?.score ?? 0);
    final opponentScore = scores.entries
        .where((e) => e.key != _myPlayerId)
        .fold<int>(0, (sum, e) => sum + (e.value as int? ?? 0));

    _stopContinueTimer();
    _stopOpponentContinueTimer();

    // The server credits the pot to the winner, or refunds both on a draw.
    final payout = data['payout'] as int? ?? 0;
    final iWon = winner != null && winner.isNotEmpty && winner == _myPlayerId;
    final refunded = winner == null || winner.isEmpty;
    final credited = (iWon || refunded) ? payout : 0;
    final entryFee = _entryFee;
    _entryFee = 0;
    if (credited > 0) _onCoinsChanged?.call(credited);

    _trackGameEnd(
      mode: active?.mode ?? prevOver?.mode ?? 'classic',
      reason: 'game_over',
      iWon: iWon,
      words: active?.wordChain.length ?? prevOver?.chainLength ?? 0,
      score: myScore,
    );

    emit(
      GameOver(
        localMatchId: -1,
        mode: active?.mode ?? prevOver?.mode ?? 'classic',
        reason: 'game_over',
        rejectedWord: prevOver?.rejectedWord,
        rejectionReason: prevOver?.rejectionReason,
        score: myScore,
        chainLength: active?.wordChain.length ?? prevOver?.chainLength ?? 0,
        wordChain: active?.wordChain ?? prevOver?.wordChain ?? const [],
        canContinue: false,
        continueTimeRemaining: 0,
        isSaved: true, // server manages persistence
        winnerId: winner,
        iWon: winner != null && winner == _myPlayerId,
        opponentScore: opponentScore,
        entryFee: entryFee,
        coinsNet: entryFee > 0 ? credited - entryFee : 0,
        myAvatarId: active?.myAvatarId ?? prevOver?.myAvatarId,
        opponentAvatarId:
            active?.opponentAvatarId ?? prevOver?.opponentAvatarId,
        opponentIsAi: active?.opponentIsAi ?? prevOver?.opponentIsAi ?? false,
      ),
    );
  }

  /// The server's follow-up to `game_over` for a rated 1v1 match: my «جام»
  /// before/after, or (`reason: pair_cap`) nothing moved. It lands on the
  /// result screen that is already up.
  void _handleWsRatingUpdate(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    final over = state;
    if (over is! GameOver) return;
    final change = RatingChange.tryParse(
      (data['rating'] as Map<String, dynamic>?)?[_myPlayerId],
    );
    if (change == null) return;
    emit(
      over.copyWith(
        rating: change,
        ratingPairCap: data['reason'] == 'pair_cap',
      ),
    );
  }

  void _handleWsMatchCancelled(
    Map<String, dynamic> data,
    Emitter<GameState> emit,
  ) {
    if (data['reason'] == 'opponent_unavailable') {
      emit(
        const GameError(
          'حریف وارد بازی نشد. سکه‌ای از تو کم نشد.',
          opponentUnavailable: true,
        ),
      );
      return;
    }
    // A tournament duel nobody (or only one player) turned up for in time: the
    // server already gave it to whoever was there (docs/tournament.md § Rules).
    if (data['reason'] == 'tournament_walkover') {
      final won = (data['winner'] as String? ?? '') == _myPlayerId;
      emit(
        GameError(
          won
              ? 'حریفت سر وقت نیومد و بازی رو بردی. جدول تورنمنت رو ببین.'
              : 'وقت ورود به این بازی تموم شد و بازی به حریفت رسید.',
          title: won ? 'بازی رو بردی!' : 'بازی از دست رفت',
          positive: won,
        ),
      );
      return;
    }
    final broke = (data['player_id'] as String? ?? '') == _myPlayerId;
    emit(
      GameError(
        broke
            ? 'سکهٔ کافی برای ورودی بازی نداری.'
            : 'حریف سکهٔ کافی برای ورودی بازی نداشت. سکه‌ای از تو کم نشد.',
        insufficientCoins: broke,
      ),
    );
  }

  void _handleWsOpponentDisconnected(Emitter<GameState> emit) {
    final active = state;
    if (active is! GameActive) return;

    emit(active.copyWith(opponentDisconnected: true));
    // game_over event will follow if disconnect persists past the 30s grace
  }

  // ---------------------------------------------------------------------------
  // Solo/AI helpers
  // ---------------------------------------------------------------------------

  Future<void> _handleGameOver({
    required Emitter<GameState> emit,
    required GameActive active,
    required String reason,
    required String? rejectedWord,
    required String? rejectionReason,
  }) async {
    _aiTimer?.cancel();
    final canContinue =
        !_tournament && active.mode == 'classic' && !active.continueUsed;

    if (canContinue) {
      emit(
        GameOver(
          localMatchId: active.localMatchId,
          mode: active.mode,
          linkPosition: active.linkPosition,
          opponentType: active.opponentType,
          reason: reason,
          rejectedWord: rejectedWord,
          rejectionReason: rejectionReason,
          score: active.score,
          chainLength: active.wordChain.length,
          wordChain: active.wordChain,
          canContinue: true,
          continueTimeRemaining: GameConstants.continueWindowSec,
          isSaved: false,
        ),
      );
      _startContinueTimer();
    } else {
      await _finalizeGame(
        emit: emit,
        localMatchId: active.localMatchId,
        mode: active.mode,
        reason: reason,
        score: active.score,
        wordChain: active.wordChain,
        canContinue: false,
        rejectedWord: rejectedWord,
        rejectionReason: rejectionReason,
        opponentScore: active.opponentScore,
        opponentType: active.opponentType,
      );
    }
  }

  void _trackGameStart(String mode, String opponentType, {bool? resumed}) {
    _gameWatch
      ..reset()
      ..start();
    _endTracked = false;
    _trackedOpponent = _analyticsOpponent(opponentType);
    trackEvent(
      mode == 'daily' ? AnalyticsEvent.dailyStart : AnalyticsEvent.gameStart,
      {
        'mode': mode,
        'opponent': _trackedOpponent,
        if (mode == 'daily') 'variant': _linkPosition,
        if (isVsAI(opponentType)) 'ai_level': resolveAIDifficulty(opponentType),
        if (resumed == true) 'resumed': true,
      },
    );
  }

  void _trackGameEnd({
    required String mode,
    required String reason,
    required bool? iWon,
    required int words,
    required int score,
  }) {
    if (_endTracked) return;
    _endTracked = true;
    _gameWatch.stop();
    trackEvent(
      mode == 'daily' ? AnalyticsEvent.dailyEnd : AnalyticsEvent.gameEnd,
      {
        'mode': mode,
        'opponent': _trackedOpponent,
        if (mode == 'daily') 'variant': _linkPosition,
        'result': iWon == null ? 'finished' : (iWon ? 'win' : 'loss'),
        'reason': reason,
        'words': words,
        'score': score,
        'duration_ms': _gameWatch.elapsedMilliseconds,
      },
    );
    flushAnalytics();
  }

  static String _analyticsOpponent(String opponentType) =>
      isVsAI(opponentType) ? 'ai' : opponentType;

  Future<void> _finalizeGame({
    required Emitter<GameState> emit,
    required int localMatchId,
    required String mode,
    required String reason,
    required int score,
    required List<String> wordChain,
    required bool canContinue,
    String? rejectedWord,
    String? rejectionReason,
    int opponentScore = 0,
    String? opponentType,
    bool? iWon,
  }) async {
    final over = GameOver(
      localMatchId: localMatchId,
      mode: mode,
      linkPosition: _isMultiplayer ? 1 : _linkPosition,
      reason: reason,
      rejectedWord: rejectedWord,
      rejectionReason: rejectionReason,
      score: score,
      chainLength: wordChain.length,
      wordChain: wordChain,
      canContinue: false,
      continueTimeRemaining: 0,
      isSaved: false,
      iWon: iWon,
      opponentScore: opponentScore,
      opponentType: opponentType,
    );
    emit(over);
    await _saveAndEmitFinal(emit, over);
  }

  Future<void> _saveAndEmitFinal(Emitter<GameState> emit, GameOver over) async {
    _trackGameEnd(
      mode: over.mode,
      reason: over.reason,
      iWon: over.iWon,
      words: over.chainLength,
      score: over.score,
    );
    if (_isMultiplayer) {
      // Server handles persistence for multiplayer games
      if (!over.isSaved) emit(over.copyWith(isSaved: true));
      return;
    }

    try {
      await _gameRepository.finishLocalGame(
        over.localMatchId,
        over.score,
        over.wordChain,
      );

      final longestWord = longestOwnWord(over.wordChain, over.opponentType);

      await _statsDao.recordGameResult(
        score: over.score,
        longestWord: longestWord,
        chainLength: over.chainLength,
      );

      // Daily challenge results must be uploaded before the result screen loads
      if (over.mode == 'daily') {
        await _syncService.sync();
      } else {
        _syncService.sync().ignore();
      }

      emit(over.copyWith(isSaved: true));
    } catch (e) {
      _log.e('Failed to save game', error: e);
      emit(over.copyWith(isSaved: true));
    }
  }

  /// Letters in [word] for scoring: the half-space (ZWNJ, U+200C) is not a
  /// letter. Mirrors Go `engine.LetterCount`.
  static int letterCount(String word) => word.replaceAll('\u200c', '').length;

  /// The score a run had earned, recomputed from its [trace]. Only valid for
  /// a trace that [ScoreTrace.covers] the chain (a solo/Daily run, where
  /// every chain word is the player's own). [timeLimitSec] is the run's turn
  /// timer (a Daily variant's own).
  static int scoreFromTrace(
    List<String> chain,
    ScoreTrace trace, {
    int timeLimitSec = GameConstants.classicTurnTimerSec,
  }) {
    var total = 0;
    for (var i = 0; i < chain.length; i++) {
      total += calculateScore(
        chain[i],
        trace.timesMs[i] / 1000.0,
        trace.streaks[i],
        timeLimitSec.toDouble(),
      );
    }
    return total;
  }

  static int calculateScore(
    String word,
    double responseTimeSec,
    int streak,
    double timeLimitSec,
  ) {
    final letters = letterCount(word);
    final baseScore = letters * 10;
    final speedBonus =
        ((timeLimitSec - responseTimeSec) * 2)
            .clamp(0.0, double.infinity)
            .toInt();
    final streakBonus = streak >= 3 ? (baseScore * 0.5).toInt() : 0;
    return baseScore + speedBonus + streakBonus + longWordBonus(letters);
  }

  /// The flat bonus a word of [letters] letters earns: nothing up to
  /// `GameConstants.longWordBonusFrom`, then `longWordBonusPerLetter` for each
  /// letter beyond it. Mirrors Go's `engine.LongWordBonus`.
  static int longWordBonus(int letters) =>
      letters <= GameConstants.longWordBonusFrom
          ? 0
          : (letters - GameConstants.longWordBonusFrom) *
              GameConstants.longWordBonusPerLetter;
}
