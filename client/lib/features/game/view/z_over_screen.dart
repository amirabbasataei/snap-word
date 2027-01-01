import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/services/audio_service.dart';
import 'package:wordchain/core/database/app_database.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/services/ad_service.dart';
import 'package:wordchain/core/services/dictionary_service.dart';
import 'package:wordchain/core/services/monetization_service.dart';
import 'package:wordchain/core/services/share_service.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/utils/avatar_initial.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/insufficient_coins_dialog.dart';
import 'package:wordchain/core/widgets/z_hud_coin_pill.dart';
import 'package:wordchain/core/widgets/z_load_state.dart';
import 'package:wordchain/core/widgets/z_state_card.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/data/link_position.dart';
import 'package:wordchain/features/game/view/game_screen.dart';
import 'package:wordchain/features/game/view/widgets/z_game_hud.dart';
import 'package:wordchain/features/game/view/widgets/z_game_scaffold.dart';
import 'package:wordchain/features/game/view/widgets/z_game_word.dart';
import 'package:wordchain/features/game/view/widgets/z_over_actions.dart';
import 'package:wordchain/features/game/view/widgets/z_over_cards.dart';
import 'package:wordchain/features/game/view/widgets/z_over_hero.dart';
import 'package:wordchain/features/game/view/widgets/z_over_rating.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/words/view/z_over_report_word.dart';
import 'package:wordchain/features/tournament/data/tournament_routes.dart';

const _aiLevels = {'ai_easy': 'آسان', 'ai_medium': 'متوسط', 'ai_hard': 'سخت'};

/// ZOver — the result screen for every match type (solo, vs-AI, true
/// multiplayer), in the "A · mascot-led" language (canvas turn 7, `ZOverA`:
/// 7i loss, 7j win). One screen: a loss (or a result not yet decided) shows
/// the broken chain with the sad mascot, the score card and — while the
/// 15 s continue window is open — the continue offer; a win shows the happy
/// mascot, the head-to-head score and the rewards. Once decided, the actions
/// are «play again», home and share.
class ZOverScreen extends StatefulWidget {
  final GameOver state;

  /// A «تورنمنت» duel: there is no rematch, the way on is the bracket.
  final String? tournamentId;

  const ZOverScreen({super.key, required this.state, this.tournamentId});

  @override
  State<ZOverScreen> createState() => _ZOverScreenState();
}

class _ZOverScreenState extends State<ZOverScreen> {
  /// The saved best chain length; null until read (and when it can't be).
  int? _recordChainLength;

  @override
  void initState() {
    super.initState();
    _loadRecord();
  }

  Future<void> _loadRecord() async {
    try {
      final stats = await getIt<StatsDao>().getStats();
      if (mounted) {
        setState(() => _recordChainLength = stats?.bestMatchStreak ?? 0);
      }
    } catch (_) {
      // Best-effort — the record bar just stays hidden.
    }
  }

  void _home(BuildContext context) => context.go('/home');

  void _share(BuildContext context, GameOver s) =>
      getIt<ShareService>().shareMatch(
        context,
        score: s.score,
        chainLength: s.chainLength,
        words: s.wordChain,
        won: s.iWon,
      );

  /// Same opponent again for solo / vs-AI; multiplayer has no rematch, so it
  /// goes back to the lobby for a new one.
  void _playAgain(BuildContext context, GameOver s) {
    final tournamentId = widget.tournamentId;
    if (tournamentId != null) {
      // `go`, not push: the bracket under the game would show the old round.
      context.go(TournamentRoutes.bracket(tournamentId));
      return;
    }
    final type = s.opponentType;
    if (type == null) {
      context.pushReplacement('/lobby');
      return;
    }
    context.pushReplacement(
      '/game',
      extra: GameRouteArgs(mode: s.mode, opponentType: type),
    );
  }

  void _handleContinue(BuildContext context, String method) async {
    final monetization = getIt<MonetizationService>();
    if (method == 'ad') {
      final watched = await getIt<AdService>().showRewardedAd();
      if (!context.mounted) return;
      if (!watched) {
        ZToast.show(
          context,
          'الان تبلیغی نیست، بعداً دوباره امتحان کن.',
          kind: ZToastKind.error,
        );
        return;
      }
    } else if (method == 'coins') {
      final spent = monetization.spendCoins(GameConstants.continueCostCoins);
      if (!spent) {
        if (context.mounted) {
          showInsufficientCoinsDialog(
            context,
            cost: GameConstants.continueCostCoins,
          );
        }
        return;
      }
      Sfx.play(Sound.coinSpend);
    }
    if (context.mounted) {
      context.read<GameBloc>().add(ContinueRequested(method));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;

    // Daily challenge auto-navigates to /daily once saved (see game_screen's
    // BlocConsumer listener) — this is a brief transitional frame, not a
    // real result screen. ZDailyAfter (Stage 3) owns the real design.
    if (state.mode == 'daily') {
      return Scaffold(
        backgroundColor: context.zs.sky3,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const HomeSceneBackground(calm: true),
            SafeArea(
              child:
                  state.isSaved
                      ? const SizedBox.shrink()
                      : const Center(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16),
                          child: ZStateCard(child: ZLoadState.loading()),
                        ),
                      ),
            ),
          ],
        ),
      );
    }

    // True multiplayer's WS-driven GameOver never sets opponentType (see
    // GameBloc._handleWsLossEvent/_handleWsGameOver).
    final isVersus = state.opponentType == null;
    final isAIDuel =
        state.opponentType != null &&
        state.opponentType!.startsWith('ai_') &&
        state.opponentScore > 0;
    final isDuel = isVersus || isAIDuel;
    // Versus: the server decides (a mistake loses regardless of score); null
    // while my own continue window is still open.
    final bool? iWon =
        isVersus
            ? state.iWon
            : (isAIDuel ? state.score > state.opponentScore : null);
    final showContinue =
        !state.isSaved && state.canContinue && state.continueTimeRemaining > 0;

    final auth = getIt<AuthCubit>().state;
    final won = iWon == true;

    return ZGameScaffold(
      header: _Hud(onClose: () => _leave(context, showContinue)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child:
            won
                ? _WinBody(state: state, auth: auth, isVersus: isVersus)
                : _LossBody(
                  state: state,
                  record: _recordChainLength,
                  isDuel: isDuel,
                  isVersus: isVersus,
                  iWon: iWon,
                ),
      ),
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
        // Buttons keep their canvas height; labels stop growing at 1.3×.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child:
              showContinue
                  ? ZOverContinueActions(
                    coinCost: GameConstants.continueCostCoins,
                    secondsLeft: state.continueTimeRemaining,
                    onVideo:
                        PlatformFeatures.rewardedAds
                            ? () => _handleContinue(context, 'ad')
                            : null,
                    onCoins: () => _handleContinue(context, 'coins'),
                    onShare: () => _share(context, state),
                    onDecline:
                        () =>
                            context.read<GameBloc>().add(const AcceptDefeat()),
                  )
                  : ZOverFinalActions(
                    playLabel:
                        widget.tournamentId != null
                            ? 'جدول تورنمنت'
                            : (isVersus ? 'حریف جدید' : 'بازی دوباره'),
                    onPlay:
                        state.isSaved ? () => _playAgain(context, state) : null,
                    onHome: () => _home(context),
                    onShare: () => _share(context, state),
                    big: won,
                  ),
        ),
      ),
    );
  }

  /// ✕: with the continue offer open it declines it (like the home square),
  /// otherwise it leaves for home.
  void _leave(BuildContext context, bool showContinue) {
    if (showContinue) {
      context.read<GameBloc>().add(const AcceptDefeat());
    } else {
      _home(context);
    }
  }
}

/// Coin balance (signed-in players) on the start side, ✕ on the end side.
class _Hud extends StatelessWidget {
  final VoidCallback onClose;

  const _Hud({required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            BlocBuilder<AuthCubit, AuthState>(
              bloc: getIt<AuthCubit>(),
              builder:
                  (context, auth) =>
                      auth is AuthAuthenticated
                          ? Padding(
                            padding: const EdgeInsetsDirectional.only(start: 7),
                            child: ZHudCoinPill(coins: auth.coins),
                          )
                          : const SizedBox.shrink(),
            ),
            const Spacer(),
            ZGameBackButton(onTap: onClose, close: true, semanticLabel: 'بستن'),
          ],
        ),
      ),
    );
  }
}

String? _longestWord(List<String> chain) =>
    chain.isEmpty ? null : chain.reduce((a, b) => a.length >= b.length ? a : b);

class _LossBody extends StatelessWidget {
  final GameOver state;
  final int? record;
  final bool isDuel;
  final bool isVersus;
  final bool? iWon;

  const _LossBody({
    required this.state,
    required this.record,
    required this.isDuel,
    required this.isVersus,
    required this.iWon,
  });

  String get _title {
    if (iWon == false) return 'باختی!';
    if (state.reason == 'ended_by_user') return 'بازی رو تموم کردی';
    return 'زنجیر پاره شد!';
  }

  String _subtitle(String? requiredLetter) {
    switch (state.reason) {
      case 'timeout':
        final position = state.linkPosition;
        return requiredLetter == null
            ? 'وقت تموم شد.'
            : position > 1
            ? 'وقت تموم شد و کلمه‌ای که ${linkCue(requiredLetter, position)} باشه نگفتی.'
            : 'وقت تموم شد و کلمه‌ای با «$requiredLetter» نگفتی.';
      case 'invalid_word':
        final word = state.rejectedWord ?? '';
        return switch (state.rejectionReason) {
          'wrong_letter' when state.linkPosition > 1 =>
            '«$word» حرف ${linkOrdinal(state.linkPosition)}ش درست نبود.',
          'wrong_letter' => '«$word» با حرف درست شروع نمی‌شد.',
          'already_used' => '«$word» قبلاً استفاده شده بود.',
          'too_short' => '«$word» خیلی کوتاه بود.',
          _ => '«$word» توی فرهنگ لغت نبود.',
        };
      case 'ended_by_user':
        return 'با میل خودت بازی رو تموم کردی.';
      case 'opponent_disconnected':
        return 'حریف از بازی خارج شد.';
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final chain = state.wordChain;
    final requiredLetter =
        chain.isEmpty ? null : DictionaryService.lastLetterOf(chain.last);
    final tail = chain.length > 3 ? chain.sublist(chain.length - 3) : chain;
    final longest = _longestWord(chain);
    final recordKnown = record != null && !isDuel;

    final stats = [
      ZOverStat('طول زنجیر', '${toPersianDigits(state.chainLength)} کلمه'),
      if (longest != null) ZOverStat('بلندترین', longest),
      // Against the AI the points are the only number; in a 1v1 they do not
      // decide the winner and the «جام» card is the result, so the
      // opponent's points are left out there.
      if (isDuel && !isVersus)
        ZOverStat('امتیاز حریف', toPersianDigits(state.opponentScore)),
      if (state.entryFee > 0)
        ZOverStat(
          'سکه',
          state.coinsNet == 0
              ? 'بدون تغییر'
              : '${state.coinsNet > 0 ? '+' : '−'}${toPersianDigits(state.coinsNet.abs())}',
          ltr: state.coinsNet != 0,
        ),
      // vs-AI chains are shared, but the record is still the one on file.
      if (isDuel && !isVersus && record != null)
        ZOverStat('رکورد تو', '${toPersianDigits(record!)} کلمه'),
    ];

    // A word the dictionary refused is the one thing a player can fix for
    // everyone: offer to report it as missing. (The word is the player's own;
    // an AI's mistaken word never reaches the loss body.)
    final refused = state.rejectedWord;
    final canReport =
        iWon != true &&
        state.rejectionReason == 'not_in_dictionary' &&
        refused != null &&
        refused.isNotEmpty &&
        refused != '???';

    return Column(
      children: [
        ZOverLossHero(
          title: _title,
          subtitle: _subtitle(requiredLetter),
          tail: tail,
          tailStart: chain.length - tail.length,
          requiredLetter: requiredLetter,
          linkPosition: state.linkPosition,
        ),
        if (canReport)
          ZOverEnter(
            kind: ZOverEnterKind.up,
            delayMs: 450,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 6),
              child: ZOverReportWord(word: refused),
            ),
          ),
        // The cup result leads a 1v1 loss; the word points follow.
        if (isVersus && ZOverRatingCard.shows(state))
          ZOverEnter(
            kind: ZOverEnterKind.up,
            delayMs: 0,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: ZOverRatingCard(state: state),
            ),
          ),
        ZOverEnter(
          kind: ZOverEnterKind.up,
          delayMs: 600,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: ZOverScoreCard(
              score: state.score,
              compact: isVersus,
              stats: stats,
              bar:
                  recordKnown && state.chainLength > 0
                      ? ZOverRecordBar(
                        chain: state.chainLength,
                        record:
                            record! < state.chainLength
                                ? state.chainLength
                                : record!,
                      )
                      : null,
            ),
          ),
        ),
        if (isDuel) ZOverFlagWordLink(chain: state.wordChain),
      ],
    );
  }
}

class _WinBody extends StatelessWidget {
  final GameOver state;
  final AuthState auth;
  final bool isVersus;

  const _WinBody({
    required this.state,
    required this.auth,
    required this.isVersus,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final level = _aiLevels[state.opponentType];
    final longest = _longestWord(state.wordChain);
    final signedIn = auth is AuthAuthenticated;
    final myLetter = avatarInitial(
      auth is AuthAuthenticated ? (auth as AuthAuthenticated).username : null,
    );

    final chips = <(int, Widget)>[
      if (state.entryFee > 0 && state.coinsNet > 0)
        (
          10,
          ZOverChip(
            kind: ZOverChipKind.amber,
            value: '+${toPersianDigits(state.coinsNet)}',
            label: 'سکه · سود این بازی',
          ),
        ),
      // XP is the game's score (GameService.AddXP); guests have no level.
      if (signedIn && state.score > 0)
        (
          10,
          ZOverChip(
            kind: ZOverChipKind.indigo,
            value: '+${toPersianDigits(state.score)}',
            label: 'تجربه',
          ),
        ),
      if (longest != null)
        (
          12,
          ZOverChip(
            kind: ZOverChipKind.surface,
            value: longest,
            label: 'بلندترین کلمه',
            valueSpan: zChainWordSpan(
              context,
              word: longest,
              index: 3,
              fontSize: 20,
              color: z.ink,
              linkPosition: state.linkPosition,
            ),
          ),
        ),
    ];

    return Column(
      children: [
        const ZOverWinHero(title: 'بردی!'),
        ZOverEnter(
          kind: ZOverEnterKind.up,
          delayMs: 450,
          child: ZOverVersusPill(
            myLetter: myLetter,
            myScore: state.score,
            opponentScore: state.opponentScore,
            opponentLetter: level != null ? null : 'ح',
            myAvatarId: state.myAvatarId,
            opponentAvatarId: state.opponentAvatarId,
            caption:
                level != null ? 'مقابل حریف هوشمند · $level' : 'مقابل حریف',
          ),
        ),
        if (chips.isNotEmpty)
          ZOverEnter(
            kind: ZOverEnterKind.up,
            delayMs: 600,
            child: Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 8),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < chips.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(flex: chips[i].$1, child: chips[i].$2),
                    ],
                  ],
                ),
              ),
            ),
          ),
        if (isVersus && ZOverRatingCard.shows(state))
          ZOverEnter(
            kind: ZOverEnterKind.up,
            delayMs: 0,
            child: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 8),
              child: ZOverRatingCard(state: state),
            ),
          ),
        ZOverFlagWordLink(chain: state.wordChain),
        const SizedBox(height: 8),
      ],
    );
  }
}
