import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/widgets/z_empty_state.dart';
import 'package:wordchain/core/widgets/z_load_state.dart';
import 'package:wordchain/core/widgets/z_state_card.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/view/game_screen.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/rewards/cubit/rewards_cubit.dart';
import 'package:wordchain/features/tournament/cubit/tournament_bracket_cubit.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';
import 'package:wordchain/features/tournament/data/tournament_routes.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_bracket_parts.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_bracket_tree.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';

/// «تورنمنت» bracket (canvas 21g–21k): the 16-player tree from the draw to
/// the champion, what is on for the player, and the one button that follows.
class TournamentBracketScreen extends StatelessWidget {
  final String id;

  const TournamentBracketScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create:
          (_) => TournamentBracketCubit(
            getIt<TournamentRepository>(),
            id,
            socket: getIt<UserSocketService>(),
          )..load(),
      child: _Connected(id: id),
    );
  }
}

class _Connected extends StatelessWidget {
  final String id;

  const _Connected({required this.id});

  void _toast(BuildContext context, TournamentActionResult r) {
    if (r is TournamentActionFailed && context.mounted) {
      ZToast.show(context, r.message, kind: ZToastKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TournamentBracketCubit>();
    return BlocBuilder<TournamentBracketCubit, TournamentBracketState>(
      builder:
          (context, state) => TournamentBracketView(
            state: state,
            now: DateTime.now,
            onBack:
                () =>
                    context.canPop()
                        ? context.pop()
                        : context.go(TournamentRoutes.list),
            onRetry: cubit.load,
            onStart: () async {
              final r = await cubit.joinMyMatch();
              if (!context.mounted) return;
              if (r is TournamentActionOk && r.roomId != null) {
                final auth = getIt<AuthCubit>().state;
                context.push(
                  '/game',
                  extra: GameRouteArgs(
                    mode: 'classic',
                    opponentType: 'multiplayer',
                    roomId: r.roomId,
                    myPlayerId: auth is AuthAuthenticated ? auth.userId : '',
                    tournamentId: id,
                  ),
                );
              }
              _toast(context, r);
            },
            onWatch:
                () => ZToast.show(
                  context,
                  'تماشای زنده هنوز آماده نیست',
                  kind: ZToastKind.info,
                ),
            onClaim: () async {
              final r = await cubit.claimPrize();
              if (!context.mounted) return;
              if (r is TournamentActionOk) {
                // `GET /rewards` is what carries the server's coin balance.
                unawaited(getIt<RewardsCubit>().refresh());
                ZToast.show(
                  context,
                  'سکه‌ها اومد تو حسابت',
                  message: tournamentMainPrizeSoon,
                  kind: ZToastKind.success,
                );
              }
              _toast(context, r);
            },
            onHome: () => context.go('/home'),
          ),
    );
  }
}

/// The page itself, driven only by [state]: what the goldens render.
class TournamentBracketView extends StatelessWidget {
  final TournamentBracketState state;
  final TournamentNow now;
  final VoidCallback onBack;
  final VoidCallback onRetry;
  final VoidCallback onStart;
  final VoidCallback onWatch;
  final VoidCallback onClaim;
  final VoidCallback onHome;

  const TournamentBracketView({
    super.key,
    required this.state,
    required this.now,
    required this.onBack,
    required this.onRetry,
    required this.onStart,
    required this.onWatch,
    required this.onClaim,
    required this.onHome,
  });

  @override
  Widget build(BuildContext context) {
    final b = state.bracket;
    final loaded = state.load == TournamentLoad.loaded && b != null;
    final copy = loaded ? TournamentBracketCopy.of(b) : null;
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground()),
          SafeArea(
            child: Column(
              children: [
                TournamentHeader(title: 'تورنمنت', onBack: onBack),
                Expanded(
                  child:
                      loaded
                          ? Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TournamentStatusCard(
                                  bracket: b,
                                  copy: copy!,
                                  now: now,
                                ),
                                const SizedBox(height: 12),
                                // The card hugs a small draw; a big one fills
                                // the page and is moved around inside it.
                                Flexible(
                                  child: TournamentCard(
                                    radius: 22,
                                    padding: const EdgeInsets.fromLTRB(
                                      4,
                                      10,
                                      4,
                                      12,
                                    ),
                                    child: TournamentBracketViewport(
                                      bracket: b,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                          : Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: ZStateCard(child: _notice()),
                            ),
                          ),
                ),
                if (loaded && !copy!.spectator)
                  TournamentBracketBar(
                    copy: copy,
                    onStart: onStart,
                    onWatch: onWatch,
                    onClaim: onClaim,
                    onHome: onHome,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _notice() => switch (state.load) {
    TournamentLoad.failed => ZLoadState.error(
      message: state.message ?? 'لود نشد',
      onRetry: onRetry,
    ),
    TournamentLoad.empty => const ZEmptyState(
      title: 'هنوز جدولی در کار نیست',
      body: 'قرعه‌کشی که انجام بشه، جدول همین‌جا میاد.',
    ),
    _ => const ZLoadState.loading(),
  };
}
