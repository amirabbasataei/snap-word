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
import 'package:wordchain/features/league/cubit/league_bracket_cubit.dart';
import 'package:wordchain/features/league/cubit/league_state.dart';
import 'package:wordchain/features/league/data/league_repository.dart';
import 'package:wordchain/features/league/view/widgets/league_bracket_parts.dart';
import 'package:wordchain/features/league/view/widgets/league_bracket_tree.dart';
import 'package:wordchain/features/league/view/widgets/league_parts.dart';

/// «لیگ حذفی» bracket (canvas 21g–21k): the 16-player tree from the draw to
/// the champion, what is on for the player, and the one button that follows.
class LeagueBracketScreen extends StatelessWidget {
  const LeagueBracketScreen({super.key});

  static const route = '/league/bracket';

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create:
          (_) => LeagueBracketCubit(
            getIt<LeagueRepository>(),
            socket: getIt<UserSocketService>(),
          )..load(),
      child: const _Connected(),
    );
  }
}

class _Connected extends StatelessWidget {
  const _Connected();

  void _toast(BuildContext context, LeagueActionResult r) {
    if (r is LeagueActionFailed && context.mounted) {
      ZToast.show(context, r.message, kind: ZToastKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<LeagueBracketCubit>();
    return BlocBuilder<LeagueBracketCubit, LeagueBracketState>(
      builder:
          (context, state) => LeagueBracketView(
            state: state,
            now: DateTime.now,
            onBack:
                () => context.canPop() ? context.pop() : context.go('/home'),
            onRetry: cubit.load,
            onStart: () async {
              final r = await cubit.joinMyMatch();
              if (!context.mounted) return;
              if (r is LeagueActionOk && r.roomId != null) {
                final auth = getIt<AuthCubit>().state;
                context.push(
                  '/game',
                  extra: GameRouteArgs(
                    mode: 'classic',
                    opponentType: 'multiplayer',
                    roomId: r.roomId,
                    myPlayerId: auth is AuthAuthenticated ? auth.userId : '',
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
              if (r is LeagueActionOk) {
                ZToast.show(
                  context,
                  'جایزه‌ات رو گرفتی',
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
class LeagueBracketView extends StatelessWidget {
  final LeagueBracketState state;
  final LeagueNow now;
  final VoidCallback onBack;
  final VoidCallback onRetry;
  final VoidCallback onStart;
  final VoidCallback onWatch;
  final VoidCallback onClaim;
  final VoidCallback onHome;

  const LeagueBracketView({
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
    final loaded = state.load == LeagueLoad.loaded && b != null;
    final copy = loaded ? LeagueBracketCopy.of(b) : null;
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground()),
          SafeArea(
            child: Column(
              children: [
                LeagueHeader(title: 'لیگ حذفی', onBack: onBack),
                Expanded(
                  child:
                      loaded
                          ? SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                LeagueStatusCard(
                                  bracket: b,
                                  copy: copy!,
                                  now: now,
                                ),
                                const SizedBox(height: 12),
                                LeagueCard(
                                  radius: 22,
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    10,
                                    12,
                                    12,
                                  ),
                                  child: LeagueBracketTree(bracket: b),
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
                  LeagueBracketBar(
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
    LeagueLoad.failed => ZLoadState.error(
      message: state.message ?? 'لود نشد',
      onRetry: onRetry,
    ),
    LeagueLoad.empty => const ZEmptyState(
      title: 'هنوز جدولی کشیده نشده',
      body: 'قرعه‌کشی که انجام بشه، جدول همین‌جا میاد.',
    ),
    _ => const ZLoadState.loading(),
  };
}
