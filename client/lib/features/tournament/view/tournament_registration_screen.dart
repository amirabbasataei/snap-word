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
import 'package:wordchain/features/auth/view/auth_gate.dart';
import 'package:wordchain/features/home/view/widgets/home_scene_background.dart';
import 'package:wordchain/features/tournament/cubit/tournament_registration_cubit.dart';
import 'package:wordchain/features/tournament/cubit/tournament_state.dart';
import 'package:wordchain/features/tournament/cubit/tournaments_cubit.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_repository.dart';
import 'package:wordchain/features/tournament/data/tournament_routes.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_parts.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_registration_cards.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_registration_info.dart';

/// «ثبت‌نام تورنمنت» (canvas 21a–21e): the tournament night, its seats, the
/// schedule, the prizes and the rules, with the bar that registers, cancels,
/// joins the waiting list or sends the player to verify their phone.
class TournamentRegistrationScreen extends StatelessWidget {
  final String id;

  const TournamentRegistrationScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create:
          (_) => TournamentRegistrationCubit(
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

  bool get _guest => getIt<AuthCubit>().state is! AuthAuthenticated;

  /// The tab's list and Home's button follow what was just done here.
  void _refreshList() => unawaited(getIt<TournamentsCubit>().load());

  Future<void> _joinWaitingList(BuildContext context) async {
    final cubit = context.read<TournamentRegistrationCubit>();
    final wasGuest = _guest;
    if (!await ensureAccount(context, returnTo: TournamentRoutes.detail(id))) {
      return;
    }
    if (wasGuest) return cubit.load(silent: true);
    final r = await cubit.joinWaitingList();
    if (!context.mounted) return;
    if (r is TournamentActionOk) {
      ZToast.show(
        context,
        'تو لیست انتظاری',
        message: 'اگه جایی خالی بشه، خبرت می‌کنیم.',
        kind: ZToastKind.success,
      );
    }
    _toastFailure(context, r);
  }

  void _toastFailure(BuildContext context, TournamentActionResult r) {
    if (r is TournamentActionFailed && context.mounted) {
      ZToast.show(context, r.message, kind: ZToastKind.error);
    }
  }

  Future<void> _register(BuildContext context) async {
    final cubit = context.read<TournamentRegistrationCubit>();
    final wasGuest = _guest;
    if (!await ensureAccount(context, returnTo: TournamentRoutes.detail(id))) {
      return;
    }
    // A new account changes what the server says about it (a phone may be
    // needed), so show that before taking the seat.
    if (wasGuest) return cubit.load(silent: true);
    final r = await cubit.register();
    _refreshList();
    if (context.mounted) _toastFailure(context, r);
  }

  Future<void> _verifyPhone(BuildContext context) async {
    final cubit = context.read<TournamentRegistrationCubit>();
    await context.push(
      '/login?return=${Uri.encodeComponent(TournamentRoutes.detail(id))}',
    );
    if (!cubit.isClosed) cubit.load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TournamentRegistrationCubit>();
    return BlocConsumer<
      TournamentRegistrationCubit,
      TournamentRegistrationState
    >(
      // Opening a tournament's page counts as having seen it (the tab's dot).
      listenWhen: (a, b) => a.load != b.load,
      listener: (context, state) {
        if (state.load == TournamentLoad.loaded) {
          unawaited(getIt<TournamentsCubit>().markSeen([id]));
        }
      },
      builder:
          (context, state) => TournamentRegistrationView(
            state: state,
            now: DateTime.now,
            onBack:
                () =>
                    context.canPop()
                        ? context.pop()
                        : context.go(TournamentRoutes.list),
            onRetry: cubit.load,
            actions: TournamentRegistrationActions(
              onRegister: () => _register(context),
              onCancel: () async {
                final r = await cubit.cancel();
                _refreshList();
                if (context.mounted) _toastFailure(context, r);
              },
              onWaitingList: () => _joinWaitingList(context),
              onOpenBracket: () => context.push(TournamentRoutes.bracket(id)),
              onVerifyPhone: () => _verifyPhone(context),
            ),
            onReminder: (on) async {
              if (_guest) {
                return ZToast.show(context, 'اول ثبت‌نام کن');
              }
              final r = await cubit.setReminder(on);
              if (context.mounted) _toastFailure(context, r);
            },
          ),
    );
  }
}

/// The page itself, driven only by [state]: what the goldens render.
class TournamentRegistrationView extends StatelessWidget {
  final TournamentRegistrationState state;
  final TournamentNow now;
  final VoidCallback onBack;
  final VoidCallback onRetry;
  final TournamentRegistrationActions actions;
  final ValueChanged<bool> onReminder;

  const TournamentRegistrationView({
    super.key,
    required this.state,
    required this.now,
    required this.onBack,
    required this.onRetry,
    required this.actions,
    required this.onReminder,
  });

  @override
  Widget build(BuildContext context) {
    final r = state.registration;
    final loaded = state.load == TournamentLoad.loaded && r != null;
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
                          ? SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (r.status ==
                                    TournamentRegistrationStatus
                                        .registered) ...[
                                  TournamentRegisteredBanner(
                                    drawMinutesBefore:
                                        r.edition.drawMinutesBefore,
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                TournamentIntroCard(registration: r, now: now),
                                const SizedBox(height: 14),
                                TournamentSeatsCard(registration: r),
                                const SizedBox(height: 14),
                                TournamentScheduleCard(edition: r.edition),
                                const SizedBox(height: 14),
                                TournamentPrizesCard(edition: r.edition),
                                const SizedBox(height: 14),
                                TournamentRulesList(
                                  edition: r.edition,
                                  reminderOn: r.reminderOn,
                                  onReminder: onReminder,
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
                if (loaded)
                  TournamentRegistrationBar(registration: r, actions: actions),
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
      title: 'این تورنمنت در دسترس نیست',
      body: 'شاید لغو شده باشه.',
    ),
    _ => const ZLoadState.loading(),
  };
}
