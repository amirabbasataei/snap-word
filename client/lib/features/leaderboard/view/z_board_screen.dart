import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/widgets/z_empty_state.dart';
import 'package:wordchain/core/widgets/z_load_state.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/core/widgets/z_ribbon_title.dart';
import 'package:wordchain/core/widgets/z_state_card.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/view/auth_gate.dart';
import 'package:wordchain/features/game/view/widgets/z_game_hud.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/features/leaderboard/cubit/leaderboard_cubit.dart';
import 'package:wordchain/features/leaderboard/data/leaderboard_repository.dart';
import 'package:wordchain/features/leaderboard/view/widgets/board_result_view.dart';
import 'package:wordchain/features/leaderboard/view/widgets/board_tabs.dart';

/// «جدول» — the leaderboard, a pushed page (`/leaderboard`, opened from Home and
/// by pushes), "A · mascot-led" (canvas `ZBoardA`): sky scene, ribbon title, a four-way segmented control, the podium, the ranked
/// list and the player's own row pinned underneath.
///
/// Tabs, from the right: «همیشه» (`type=alltime`, every registered player by
/// rating; the one the board opens on), «این هفته» (`type=global`, the net «جام»
/// of the week's rated games), «چالش» (`GET /daily/leaderboard`, today's Daily
/// Challenge, word points; three sub-tabs «حرف اول / دوم / سوم», one board per
/// type) and «دوستان» (`type=friends`, friends by rating). The canvas's
/// «بلندترین زنجیر» sub-line is real only on the daily board (`chain_length`);
/// the rating boards show the games behind a row instead (with the wins and
/// losses on the weekly and all-time boards). No rank deltas, leagues or player
/// counts exist on the server, so none are drawn.
class ZBoardScreen extends StatelessWidget {
  /// Clock for the countdowns; tests pass a fixed one.
  final DateTime Function()? clock;

  const ZBoardScreen({super.key, this.clock});

  @override
  Widget build(BuildContext context) {
    // GET /leaderboard is behind auth on the backend, so a guest gets a login
    // card instead of a call that would 401. The cubit is keyed by user id:
    // signing up from that card, or another account, starts from scratch.
    return BlocBuilder<AuthCubit, AuthState>(
      bloc: getIt<AuthCubit>(),
      builder: (context, authState) {
        if (authState is! AuthAuthenticated) {
          return const _BoardFrame(child: _GuestBody());
        }
        return BlocProvider(
          key: ValueKey('board-${authState.userId}'),
          create:
              (_) => LeaderboardCubit(
                repository: getIt<LeaderboardRepository>(),
                currentUserId: authState.userId,
              )..load(),
          child: _BoardView(username: authState.username, clock: clock),
        );
      },
    );
  }
}

/// Scene, ribbon title and a body slot — what every state shares.
class _BoardFrame extends StatelessWidget {
  final Widget child;

  const _BoardFrame({required this.child});

  /// A push or a deep link opens the board with nothing under it.
  void _back(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    // The system back button follows the same way out.
    return PopScope(
      canPop: context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back(context);
      },
      child: Scaffold(
        backgroundColor: context.zs.sky3,
        body: Stack(
          children: [
            const Positioned.fill(child: HomeSceneBackground()),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                    child: Row(
                      children: [
                        ZGameBackButton(onTap: () => _back(context)),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Center(
                            child: ZRibbonTitle(
                              'جدول',
                              accent: ZDialogAccent.indigo,
                              expand: false,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10 + 44),
                      ],
                    ),
                  ),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuestBody extends StatelessWidget {
  const _GuestBody();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
      child: ZStateCard(
        child: ZEmptyState(
          title: 'جدول رو ببین',
          body: 'برای دیدن جدول امتیازها، یه نام کاربری بذار',
          actionLabel: 'شروع',
          onAction: () => ensureAccount(context, returnTo: '/leaderboard'),
        ),
      ),
    );
  }
}

class _BoardView extends StatelessWidget {
  final String username;
  final DateTime Function()? clock;

  const _BoardView({required this.username, required this.clock});

  @override
  Widget build(BuildContext context) {
    return _BoardFrame(
      child: BlocBuilder<LeaderboardCubit, LeaderboardState>(
        builder: (context, state) {
          final cubit = context.read<LeaderboardCubit>();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: BoardTabs(selected: state.tab, onSelect: cubit.select),
              ),
              if (state.tab == BoardTab.daily)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: DailyVariantTabs(
                    selected: state.dailyVariant,
                    onSelect: cubit.selectDailyVariant,
                  ),
                ),
              Expanded(
                child: _TabBody(
                  state: state,
                  username: username,
                  now: (clock ?? DateTime.now)(),
                  onRetry: cubit.load,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TabBody extends StatelessWidget {
  final LeaderboardState state;
  final String username;
  final DateTime now;
  final VoidCallback onRetry;

  const _TabBody({
    required this.state,
    required this.username,
    required this.now,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final result = state.current;
    if (result == null) {
      final error = state.errors[state.tab];
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        child: ZStateCard(
          child:
              error != null
                  ? ZLoadState.error(message: error, onRetry: onRetry)
                  : const ZLoadState.loading(),
        ),
      );
    }

    final tab = state.tab;
    final mine = state.currentUserId;
    final entries = result.entries;
    // The friends board always holds the player, so «no friends» is a board of
    // one.
    final empty =
        entries.isEmpty ||
        (tab == BoardTab.friends &&
            entries.every((e) => e.userId == state.currentUserId));
    if (empty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        child: ZStateCard(
          child: _EmptyBoard(tab: tab, dailyVariant: state.dailyVariant),
        ),
      );
    }

    return BoardResultView(
      tab: tab,
      result: result,
      currentUserId: mine,
      username: username,
      selfAvatarId: state.selfAvatarId,
      now: now,
      dailyVariant: state.dailyVariant,
    );
  }
}

class _EmptyBoard extends StatelessWidget {
  final BoardTab tab;
  final int dailyVariant;

  const _EmptyBoard({required this.tab, required this.dailyVariant});

  @override
  Widget build(BuildContext context) {
    return switch (tab) {
      BoardTab.weekly => const ZEmptyState(
        title: 'این هفته هنوز بازی آنلاینی نبوده',
        body: 'اولین نفر باش. یه بازی آنلاین بزن.',
      ),
      BoardTab.daily => ZEmptyState(
        mood: ZMascotMood.thinking,
        title: 'امروز هنوز کسی بازی نکرده',
        body: 'اولین نفر چالش روزانه باش!',
        actionLabel: 'چالش روزانه',
        onAction: () => context.push('/daily?variant=$dailyVariant'),
      ),
      BoardTab.allTime => const ZEmptyState(
        title: 'هنوز کسی توی جدول نیست',
        body: 'اولین نفر باش. یه بازی آنلاین بزن.',
      ),
      BoardTab.friends => ZEmptyState(
        title: 'هنوز دوستی نداری',
        body: 'دوست اضافه کن تا جام همتون رو کنار هم ببینی.',
        actionLabel: 'افزودن دوست',
        onAction: () => context.go('/friends'),
      ),
    };
  }
}
