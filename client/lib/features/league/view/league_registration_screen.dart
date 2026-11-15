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
import 'package:wordchain/features/league/cubit/league_registration_cubit.dart';
import 'package:wordchain/features/league/cubit/league_state.dart';
import 'package:wordchain/features/league/data/league_models.dart';
import 'package:wordchain/features/league/data/league_repository.dart';
import 'package:wordchain/features/league/view/widgets/league_parts.dart';
import 'package:wordchain/features/league/view/widgets/league_registration_cards.dart';
import 'package:wordchain/features/league/view/widgets/league_registration_info.dart';

/// «ثبت‌نام لیگ حذفی» (canvas 21a–21e): the league night, its seats, the
/// schedule, the prizes and the rules, with the bar that registers, cancels,
/// joins the waiting list or sends the player to verify their phone.
class LeagueRegistrationScreen extends StatelessWidget {
  const LeagueRegistrationScreen({super.key});

  static const route = '/league/register';

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create:
          (_) => LeagueRegistrationCubit(
            getIt<LeagueRepository>(),
            socket: getIt<UserSocketService>(),
          )..load(),
      child: const _Connected(),
    );
  }
}

class _Connected extends StatelessWidget {
  const _Connected();

  void _toastFailure(BuildContext context, LeagueActionResult r) {
    if (r is LeagueActionFailed && context.mounted) {
      ZToast.show(context, r.message, kind: ZToastKind.error);
    }
  }

  Future<void> _register(BuildContext context) async {
    final cubit = context.read<LeagueRegistrationCubit>();
    final wasGuest = getIt<AuthCubit>().state is! AuthAuthenticated;
    if (!await ensureAccount(
      context,
      returnTo: LeagueRegistrationScreen.route,
    )) {
      return;
    }
    // A new account changes what the server says about it (a phone may be
    // needed), so show that before taking the seat.
    if (wasGuest) return cubit.load(silent: true);
    final r = await cubit.register();
    if (context.mounted) _toastFailure(context, r);
  }

  Future<void> _verifyPhone(BuildContext context) async {
    final cubit = context.read<LeagueRegistrationCubit>();
    await context.push(
      '/login?return=${Uri.encodeComponent(LeagueRegistrationScreen.route)}',
    );
    if (!cubit.isClosed) cubit.load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<LeagueRegistrationCubit>();
    return BlocBuilder<LeagueRegistrationCubit, LeagueRegistrationState>(
      builder:
          (context, state) => LeagueRegistrationView(
            state: state,
            now: DateTime.now,
            onBack:
                () => context.canPop() ? context.pop() : context.go('/home'),
            onRetry: cubit.load,
            actions: LeagueRegistrationActions(
              onRegister: () => _register(context),
              onCancel: () async {
                final r = await cubit.cancel();
                if (context.mounted) _toastFailure(context, r);
              },
              onWaitingList: () async {
                final r = await cubit.joinWaitingList();
                if (!context.mounted) return;
                if (r is LeagueActionOk) {
                  ZToast.show(
                    context,
                    'تو لیست انتظاری',
                    message: 'اگه جایی خالی بشه، خبرت می‌کنیم.',
                    kind: ZToastKind.success,
                  );
                }
                _toastFailure(context, r);
              },
              onOpenBracket: () => context.push('/league/bracket'),
              onVerifyPhone: () => _verifyPhone(context),
            ),
            onReminder: (on) async {
              final r = await cubit.setReminder(on);
              if (context.mounted) _toastFailure(context, r);
            },
          ),
    );
  }
}

/// The page itself, driven only by [state]: what the goldens render.
class LeagueRegistrationView extends StatelessWidget {
  final LeagueRegistrationState state;
  final LeagueNow now;
  final VoidCallback onBack;
  final VoidCallback onRetry;
  final LeagueRegistrationActions actions;
  final ValueChanged<bool> onReminder;

  const LeagueRegistrationView({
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
    final loaded = state.load == LeagueLoad.loaded && r != null;
    return Scaffold(
      backgroundColor: context.zs.sky3,
      body: Stack(
        children: [
          const Positioned.fill(child: HomeSceneBackground()),
          SafeArea(
            child: Column(
              children: [
                LeagueHeader(title: 'ثبت‌نام لیگ حذفی', onBack: onBack),
                Expanded(
                  child:
                      loaded
                          ? SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (r.status ==
                                    LeagueRegistrationStatus.registered) ...[
                                  LeagueRegisteredBanner(drawMinutesBefore: 5),
                                  const SizedBox(height: 14),
                                ],
                                LeagueIntroCard(registration: r, now: now),
                                const SizedBox(height: 14),
                                LeagueSeatsCard(registration: r),
                                const SizedBox(height: 14),
                                LeagueScheduleCard(edition: r.edition),
                                const SizedBox(height: 14),
                                LeaguePrizesCard(edition: r.edition),
                                const SizedBox(height: 14),
                                LeagueRulesList(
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
                  LeagueRegistrationBar(registration: r, actions: actions),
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
      title: 'فعلاً لیگی در کار نیست',
      body: 'وقتی لیگ بعدی اعلام بشه، همین‌جا می‌بینی.',
    ),
    _ => const ZLoadState.loading(),
  };
}
