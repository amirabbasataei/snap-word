import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/services/audio_service.dart';
import 'package:wordchain/core/services/perks_catalog_service.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/widgets/insufficient_coins_dialog.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/game/view/widgets/z_exit_confirm.dart';
import 'package:wordchain/features/game/view/widgets/z_taunt_tray.dart';
import 'package:wordchain/features/party/audio/party_sounds.dart';
import 'package:wordchain/features/party/cubit/party_game_bloc.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_room_keeper.dart';
import 'package:wordchain/features/party/party_routes.dart';
import 'package:wordchain/features/party/view/party_game_screen.dart';
import 'package:wordchain/features/party/view/party_over_screen.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_frame.dart';
import 'package:wordchain/features/profile/data/profile_repository.dart';
import 'package:wordchain/features/rewards/cubit/rewards_cubit.dart';
import 'package:wordchain/features/words/view/flag_word_dialog.dart';

/// `/party-game`: the running game of a room and its result.
class PartyGamePage extends StatefulWidget {
  final String roomId;

  const PartyGamePage({super.key, required this.roomId});

  @override
  State<PartyGamePage> createState() => _PartyGamePageState();
}

class _PartyGamePageState extends State<PartyGamePage> {
  late final PartyGameBloc _bloc;
  late final GoRouter _router = GoRouter.of(context);
  bool _listening = false;
  bool _done = false;
  bool _premium = false;

  @override
  void initState() {
    super.initState();
    getIt<PartyRoomKeeper>().release();
    final auth = getIt<AuthCubit>().state;
    _bloc = PartyGameBloc(
      repository: getIt<PartyRepository>(),
      socket: getIt<PartySocket>(),
      roomId: widget.roomId,
      myId: auth is AuthAuthenticated ? auth.userId : '',
    )..add(const PartyGameOpened());
    Sfx.music(MusicTrack.game);
    unawaited(_loadPremium());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listening) return;
    _listening = true;
    _router.routerDelegate.addListener(_openWaitingRoom);
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_openWaitingRoom);
    _bloc.close();
    Sfx.music(MusicTrack.menu);
    super.dispose();
  }

  /// A rematch: the room is waiting again and the player has a seat in it.
  void _openWaitingRoom() {
    if (_done ||
        !mounted ||
        _bloc.state.phase != PartyGamePhase.waitingRoom ||
        currentRoutePath(_router) != PartyRoutes.game) {
      return;
    }
    _done = true;
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    _router.pushReplacement(PartyRoutes.waiting(widget.roomId));
  }

  void _exit() {
    if (_done || !mounted) return;
    _done = true;
    leavePartyPage(context);
  }

  /// The fee and the prize move coins on the server: read the balance again.
  void _refreshCoins() {
    if (getIt.isRegistered<RewardsCubit>()) {
      unawaited(getIt<RewardsCubit>().refresh());
    }
  }

  void _onPhase(BuildContext context, PartyGameState state) {
    switch (state.phase) {
      case PartyGamePhase.playing:
        Sfx.music(MusicTrack.game);
        _refreshCoins();
      case PartyGamePhase.finished:
        // Silence on the result: the win / lose sting stands alone.
        Sfx.music(null);
        _refreshCoins();
      case PartyGamePhase.waitingRoom:
        _openWaitingRoom();
      case PartyGamePhase.removed:
        final idle = state.player(state.myId)?.out == PartyOutReason.afk;
        ZToast.show(context, idle ? PartyCopy.idleRemoved : PartyCopy.removed);
        _exit();
      case PartyGamePhase.closed:
        ZToast.show(context, PartyCopy.closedReason(state.closedReason ?? ''));
        _exit();
      case PartyGamePhase.left:
        _exit();
      case PartyGamePhase.connecting:
        break;
    }
  }

  /// What is said once: a rejected word or taunt, a socket error.
  void _onSignal(
    BuildContext context,
    PartyGameState before,
    PartyGameState state,
  ) {
    if (state.rejection case final r? when r != before.rejection) {
      ZToast.show(
        context,
        PartyCopy.rejectedWord(r.code),
        kind: ZToastKind.error,
      );
    }
    if (state.tauntRejection case final r? when r != before.tauntRejection) {
      ZToast.show(
        context,
        r.code == 'rate_limited' ? tauntRuleText() : errorMessageFor(r.code),
      );
    }
    if (state.error case final e? when e != before.error) {
      if (e.code == 'insufficient_coins') {
        unawaited(
          showInsufficientCoinsDialog(context, cost: state.settings?.fee),
        );
      } else {
        ZToast.show(context, e.text, kind: ZToastKind.error);
      }
    }
  }

  /// ✕, the back button or «خروج»: a player still in loses the fee, so asks.
  Future<void> _leave() async {
    final state = _bloc.state;
    final table = state.table;
    if (state.phase != PartyGamePhase.playing ||
        table == null ||
        table.me.out) {
      _bloc.add(const PartyGameLeft());
      return;
    }
    StreamSubscription<PartyGameState>? sub;
    final leave = await showZDialog<bool>(
      context,
      builder: (dialogContext) {
        // The game may end, or the seat go, while the question is up.
        sub ??= _bloc.stream.listen((s) {
          if (s.phase != PartyGamePhase.playing && dialogContext.mounted) {
            Navigator.of(dialogContext).maybePop();
          }
        });
        return ZExitConfirm(
          mode: ZExitMode.party,
          chainLength: table.words.length,
          score: 0,
          entryFee: state.settings?.fee ?? 0,
          onStay: () => Navigator.of(dialogContext).pop(false),
          onLeave: () => Navigator.of(dialogContext).pop(true),
        );
      },
    );
    unawaited(sub?.cancel());
    if (leave == true && mounted) _bloc.add(const PartyGameLeft());
  }

  void _taunt() {
    showZDialog<void>(
      context,
      builder:
          (dialogContext) => ZTauntTray(
            catalog: getIt<PerksCatalogService>(),
            onSend: (id) {
              _bloc.add(PartyTauntSent(id));
              Navigator.of(dialogContext).pop();
            },
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
    );
  }

  /// A message written without a connection would be lost without a word.
  bool _message(String text) {
    if (_bloc.state.link != PartyLink.open) {
      ZToast.show(context, PartyCopy.notConnected);
      return false;
    }
    _bloc.add(PartyMessageSent(text));
    return true;
  }

  /// The seat says what the player was when they sat down; they may have
  /// subscribed since. The server decides either way.
  Future<void> _loadPremium() async {
    try {
      final perks = await getIt<ProfileRepository>().fetchPerks();
      if (mounted) setState(() => _premium = perks.isPremium);
    } on ProfileException {
      // The seat's word stands.
    }
  }

  void _again() {
    final state = _bloc.state;
    if (state.closedReason != null) {
      ZToast.show(context, PartyCopy.closedReason(state.closedReason!));
    } else if (state.link != PartyLink.open) {
      ZToast.show(context, PartyCopy.notConnected);
    } else {
      _bloc.add(const PartyRematchRequested());
    }
  }

  /// The bots (and players) may use a word the dictionary should not have.
  void _report() => showFlagWordDialog(
    context,
    chain: [for (final w in _bloc.state.chain) w.word],
    source: 'party',
  );

  void _submit(String word) {
    // Typed while the connection is down: it would be lost without a word.
    if (_bloc.state.link != PartyLink.open) {
      ZToast.show(context, PartyCopy.notConnected);
      return;
    }
    _bloc.add(PartyWordSubmitted(word));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: _Listeners(
        bloc: _bloc,
        onPhase: _onPhase,
        onSignal: _onSignal,
        child: BlocBuilder<PartyGameBloc, PartyGameState>(
          bloc: _bloc,
          builder: (context, state) {
            void retry() => _bloc.add(const PartyReconnectRequested());
            final table = state.table;
            final result = state.result;
            if (result != null && state.phase == PartyGamePhase.finished) {
              return PartyOverView(
                result: result,
                onAgain: _again,
                onExit: () => _bloc.add(const PartyGameLeft()),
                onReport: state.chain.isEmpty ? null : _report,
              );
            }
            if (table == null) {
              return PartyLoadingFrame(
                lost: state.link == PartyLink.lost,
                onClose: _leave,
                onRetry: retry,
              );
            }
            return PartyLinkOverlay(
              link: state.link,
              onRetry: retry,
              child: PartyGameView(
                state: table,
                chooseSeconds:
                    getIt<PartyRepository>().lastConfig.chooseSeconds,
                onLeave: _leave,
                onSubmit: _submit,
                onChoose: (id) => _bloc.add(PartyNextChosen(id)),
                onTaunt: _taunt,
                premium:
                    _premium || (state.player(state.myId)?.premium ?? false),
                onMessage: _message,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Sounds, one-off messages and leaving the page, apart from what is drawn.
class _Listeners extends StatefulWidget {
  final PartyGameBloc bloc;
  final void Function(BuildContext, PartyGameState) onPhase;
  final void Function(BuildContext, PartyGameState, PartyGameState) onSignal;
  final Widget child;

  const _Listeners({
    required this.bloc,
    required this.onPhase,
    required this.onSignal,
    required this.child,
  });

  @override
  State<_Listeners> createState() => _ListenersState();
}

class _ListenersState extends State<_Listeners> {
  late PartyGameState _before = widget.bloc.state;

  @override
  Widget build(BuildContext context) {
    return BlocListener<PartyGameBloc, PartyGameState>(
      bloc: widget.bloc,
      listener: (context, state) {
        final before = _before;
        _before = state;
        for (final sound in soundsForParty(before, state)) {
          Sfx.play(sound);
        }
        widget.onSignal(context, before, state);
        if (before.phase != state.phase) widget.onPhase(context, state);
      },
      child: widget.child,
    );
  }
}
