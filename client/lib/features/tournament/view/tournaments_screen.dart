import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/utils/tab_refresh.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_empty_state.dart';
import 'package:wordchain/core/widgets/z_load_state.dart';
import 'package:wordchain/core/widgets/z_ribbon_title.dart';
import 'package:wordchain/core/widgets/z_state_card.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/view/auth_gate.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/cubit/tournaments_cubit.dart';
import 'package:wordchain/features/tournament/data/tournament_routes.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_list_cards.dart';

/// The «تورنمنت» tab: the tournaments that are on or coming and the finished
/// ones, with their prizes, champions and brackets. Open to players without an
/// account — seeing what can be won is the reason to make one.
class TournamentsScreen extends StatelessWidget {
  const TournamentsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = getIt<TournamentsCubit>();
    return TabRefreshListener(
      index: MainTab.tournament,
      onRefresh: (_) => unawaited(cubit.load()),
      child: BlocBuilder<AuthCubit, AuthState>(
        bloc: getIt<AuthCubit>(),
        builder:
            (context, auth) => BlocBuilder<TournamentsCubit, TournamentsState>(
              bloc: cubit,
              builder:
                  (context, state) => TournamentsView(
                    state: state,
                    guest: auth is! AuthAuthenticated,
                    onRetry: cubit.load,
                    onJoin: () async {
                      if (await ensureAccount(
                        context,
                        returnTo: TournamentRoutes.list,
                      )) {
                        unawaited(cubit.load());
                      }
                    },
                    onOpen: (id) => context.push(TournamentRoutes.detail(id)),
                    onBracket:
                        (id) => context.push(TournamentRoutes.bracket(id)),
                  ),
            ),
      ),
    );
  }
}

/// The page itself, driven only by [state].
class TournamentsView extends StatelessWidget {
  final TournamentsState state;
  final bool guest;
  final VoidCallback onRetry;
  final VoidCallback onJoin;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onBracket;

  const TournamentsView({
    super.key,
    required this.state,
    required this.guest,
    required this.onRetry,
    required this.onJoin,
    required this.onOpen,
    required this.onBracket,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground()),
          SafeArea(
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(14, 10, 14, 0),
                  child: Center(
                    child: ZRibbonTitle(
                      'تورنمنت',
                      accent: ZDialogAccent.indigo,
                      expand: false,
                    ),
                  ),
                ),
                Expanded(child: _body()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _notice(Widget child) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
    child: ZStateCard(child: child),
  );

  Widget _body() {
    switch (state.load) {
      case TournamentLoad.loading:
        return _notice(const ZLoadState.loading());
      case TournamentLoad.failed:
        return _notice(
          ZLoadState.error(
            message: state.message ?? 'لود نشد',
            onRetry: onRetry,
          ),
        );
      case TournamentLoad.empty:
        return _notice(
          const ZEmptyState(
            title: 'فعلاً تورنمنتی در کار نیست',
            body: 'وقتی تورنمنت جدید بیاد، همین‌جا می‌بینیش.',
          ),
        );
      case TournamentLoad.loaded:
        final active = state.overview.active;
        final completed = state.overview.completed;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          children: [
            if (guest) ...[
              TournamentGuestCard(
                prize:
                    active.isEmpty || active.first.edition.prizes.isEmpty
                        ? null
                        : active.first.edition.prizes.first,
                onJoin: onJoin,
              ),
              const SizedBox(height: 16),
            ],
            if (active.isNotEmpty)
              const TournamentListTitle('تورنمنت‌های فعال'),
            for (final t in active) ...[
              TournamentListCard(
                key: ValueKey('tournament-${t.edition.id}'),
                summary: t,
                onOpen: () => onOpen(t.edition.id),
                onBracket: t.drawn ? () => onBracket(t.edition.id) : null,
              ),
              const SizedBox(height: 16),
            ],
            if (completed.isNotEmpty) const TournamentListTitle('تموم‌شده‌ها'),
            for (final t in completed) ...[
              TournamentListCard(
                key: ValueKey('tournament-${t.edition.id}'),
                summary: t,
                onOpen: () => onOpen(t.edition.id),
                onBracket: t.drawn ? () => onBracket(t.edition.id) : null,
              ),
              const SizedBox(height: 16),
            ],
          ],
        );
    }
  }
}
