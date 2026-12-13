import 'package:wordchain/core/widgets/insufficient_coins_dialog.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/theme/app_spacing.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/widgets/z_empty_state.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/core/widgets/z_state_card.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/audio/game_sound_listener.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/view/z_over_screen.dart';
import 'package:wordchain/features/game/view/z_play_screen.dart';
import 'package:wordchain/features/game/view/z_solo_screen.dart';
import 'package:wordchain/features/game/view/z_versus_screen.dart';
import 'package:wordchain/features/game/view/widgets/z_opp_deciding.dart';
import 'package:wordchain/features/game/view/widgets/z_exit_confirm.dart';
import 'package:wordchain/features/game/view/widgets/z_wait_opponent_gate.dart';
import 'package:wordchain/features/words/view/missing_word_toast.dart';

class GameRouteArgs {
  final String mode; // classic | daily
  final String
  opponentType; // solo | ai_easy | ai_medium | ai_hard | multiplayer
  final int? resumeMatchId;
  final String? roomId; // multiplayer WS room
  final String? myPlayerId; // authenticated user's UUID
  final String? startLetter; // daily challenge: first required letter
  final String? opponentName; // friend challenge: shown while waiting to join

  /// Daily challenge: the letter position that links words (1 classic, 2/3
  /// the harder variants).
  final int linkPosition;

  /// A «تورنمنت» duel (opened from the bracket): the result screen leads
  /// back to the bracket instead of a rematch.
  final String? tournamentId;

  const GameRouteArgs({
    required this.mode,
    required this.opponentType,
    this.resumeMatchId,
    this.roomId,
    this.myPlayerId,
    this.startLetter,
    this.opponentName,
    this.linkPosition = 1,
    this.tournamentId,
  });

  bool get isMultiplayer => roomId != null;
}

// Entry points that skip myPlayerId (friend challenges) would otherwise leave
// the bloc unable to tell whose turn a multiplayer game_start refers to.
String? _authenticatedUserId() {
  final auth = getIt<AuthCubit>().state;
  return auth is AuthAuthenticated ? auth.userId : null;
}

class GameScreen extends StatelessWidget {
  final GameRouteArgs args;

  const GameScreen({super.key, required this.args});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create:
          (_) => GameBloc(
            gameRepository: getIt(),
            dictionaryService: getIt(),
            statsDao: getIt(),
            syncService: getIt(),
            prefs: getIt(),
            wsService: getIt(),
            onCoinsChanged: (delta) => getIt<AuthCubit>().creditCoins(delta),
          )..add(
            GameStarted(
              mode: args.mode,
              opponentType: args.opponentType,
              resumeMatchId: args.resumeMatchId,
              roomId: args.roomId,
              myPlayerId: args.myPlayerId ?? _authenticatedUserId(),
              startLetter: args.startLetter,
              linkPosition: args.linkPosition,
              tournament: args.tournamentId != null,
            ),
          ),
      child: GameSoundListener(child: _GameView(args: args)),
    );
  }
}

class _GameView extends StatelessWidget {
  final GameRouteArgs args;

  const _GameView({required this.args});

  @override
  Widget build(BuildContext context) {
    return BlocListener<GameBloc, GameState>(
      // Power-up feedback: transient notices, and the balance reported by a
      // paid use pushed into the app-wide coin balance.
      listenWhen:
          (prev, curr) =>
              curr is GameActive &&
              (prev is! GameActive ||
                  curr.powerupNoticeSeq != prev.powerupNoticeSeq ||
                  curr.coinBalance != prev.coinBalance),
      listener: (context, state) {
        if (state is! GameActive) return;
        final coins = state.coinBalance;
        if (coins != null) getIt<AuthCubit>().setCoins(coins);
        final notice = state.powerupNotice;
        if (notice != null) {
          ZToast.show(context, notice);
        }
      },
      child: BlocListener<GameBloc, GameState>(
        // A life lost to a word the dictionary refused: offer to report it.
        // Solo's last life ends on ZOver, which has its own report pill; the
        // Daily Challenge has no result screen, so its final loss is covered
        // here too.
        listenWhen: _isMissedWordMistake,
        listener: (context, state) {
          final word =
              state is GameActive
                  ? state.lastMistakeWord
                  : (state as GameOver).rejectedWord;
          if (word != null) showMissingWordToast(context, word);
        },
        child: _buildGame(context),
      ),
    );
  }

  /// True at the moment a solo/daily mistake with a refused dictionary word
  /// happens, i.e. [prev] → [curr] lost a life or ended the Daily Challenge.
  static bool _isMissedWordMistake(GameState prev, GameState curr) {
    if (prev is! GameActive) return false;
    if (curr is GameActive) {
      return curr.livesRemaining < prev.livesRemaining &&
          curr.lastMistakeReason == 'not_in_dictionary' &&
          curr.lastMistakeWord != null;
    }
    return curr is GameOver &&
        curr.mode == 'daily' &&
        curr.rejectionReason == 'not_in_dictionary' &&
        curr.rejectedWord != null;
  }

  Widget _activeScreen(GameActive state) {
    if (state.opponentType == 'solo') return ZSoloActiveScreen(state: state);
    if (state.isVsAI) return ZPlayActiveScreen(state: state);
    // Material ancestor for the overlays' Text — outside a Scaffold they
    // otherwise render with the yellow double-underline debug style.
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          ZVersusActiveScreen(state: state),
          if (state.opponentContinueWindowActive)
            ZOppDecidingOverlay(
              remaining: state.opponentContinueWindowRemaining,
              lossReason: state.opponentLossReason,
            ),
          if (state.opponentDisconnected) const _DisconnectedBanner(),
        ],
      ),
    );
  }

  Widget _buildGame(BuildContext context) {
    return BlocConsumer<GameBloc, GameState>(
      listenWhen:
          (prev, curr) =>
              (curr is GameOver &&
                  curr.isSaved &&
                  prev is GameOver &&
                  !prev.isSaved) ||
              (curr is GameError && curr.insufficientCoins),
      listener: (context, state) {
        if (state is GameError) {
          showInsufficientCoinsDialog(context);
          return;
        }
        // Daily challenge: auto-navigate to result screen once saved
        // Pop (not go): the daily screen that launched the game is still
        // underneath, and `go('/daily')` would reuse it without telling it to
        // reload — it kept showing the first attempt after the paid retry.
        // Popping completes its `push('/game')` future, which reloads it.
        if (state is GameOver && state.mode == 'daily') {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go(
              state.linkPosition > 1
                  ? '/daily?variant=${state.linkPosition}'
                  : '/daily',
            );
          }
        }
      },
      builder: (context, state) {
        // A multiplayer room first waits for its second player (canvas 22a–d);
        // the gate stays mounted from then on so it can show «حریفت اومد».
        if (args.isMultiplayer) {
          return ZWaitOpponentGate(
            state: state,
            opponentName: args.opponentName ?? 'حریف',
            onCancel: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/home');
              }
            },
            builder: (context) => _content(context, state),
          );
        }
        return _content(context, state);
      },
    );
  }

  Widget _content(BuildContext context, GameState state) {
    final z = context.z;

    if (state is GameLoading || state is GameInitial) {
      return Scaffold(
        backgroundColor: z.paper,
        body: Center(
          child: CircularProgressIndicator(strokeWidth: 2, color: z.indigo),
        ),
      );
    }

    if (state is GameError) {
      return ZGameErrorView(
        error: state,
        onBack: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/home');
          }
        },
      );
    }

    // ZOver handles solo, vs-AI and true multiplayer (see its dispatch).
    if (state is GameOver) {
      return ZOverScreen(state: state, tournamentId: args.tournamentId);
    }

    if (state is GameActive) {
      // The system back button / gesture asks the same question as the
      // top-bar back button instead of leaving the running game.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) zShowEndGameDialog(context);
        },
        child: _activeScreen(state),
      );
    }

    return const SizedBox.shrink();
  }
}

// ---------------------------------------------------------------------------
// Disconnected banner — server holds the room for the 30s grace window.
// ---------------------------------------------------------------------------

class _DisconnectedBanner extends StatelessWidget {
  const _DisconnectedBanner();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return PositionedDirectional(
      // Below the ZVersus header (pill row + the entry-fee chip row).
      top: MediaQuery.of(context).padding.top + 120,
      start: ZSpacing.screenGutter,
      end: ZSpacing.screenGutter,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: ZSpacing.lg,
          vertical: 10,
        ),
        decoration: BoxDecoration(
          color: z.coral,
          borderRadius: BorderRadius.circular(ZRadius.tileMax),
        ),
        child: Row(
          children: [
            Icon(Icons.wifi_off_rounded, color: z.onCoral, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'اتصال حریف قطع شد. ${toPersianDigits(GameConstants.reconnectGraceSec)} ثانیه صبر می‌کنیم…',
                style: ZTypography.metaLabel.copyWith(
                  color: z.onCoral,
                  fontSize: 12.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A match that could not run (cancelled room, tournament walkover, …): the
/// mascot-led state card on the calm sky scene, like the other no-list screens.
class ZGameErrorView extends StatelessWidget {
  final GameError error;
  final VoidCallback onBack;

  const ZGameErrorView({super.key, required this.error, required this.onBack});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground(calm: true)),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZSpacing.screenGutter,
                ),
                child: ZStateCard(
                  child: ZEmptyState(
                    mood: error.positive ? ZMascotMood.happy : ZMascotMood.sad,
                    title: error.title ?? 'یه مشکلی پیش اومد',
                    body: error.message,
                    actionLabel: 'بازگشت',
                    onAction: onBack,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
