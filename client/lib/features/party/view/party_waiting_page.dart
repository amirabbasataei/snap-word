import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/services/share_service.dart';
import 'package:wordchain/core/widgets/insufficient_coins_dialog.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_form_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/features/home/view/widgets/home_level_dialog.dart';
import 'package:wordchain/features/party/cubit/party_room_cubit.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_room_keeper.dart';
import 'package:wordchain/features/party/party_routes.dart';
import 'package:wordchain/features/party/view/party_invite_dialog.dart';
import 'package:wordchain/features/party/view/party_waiting_screen.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_frame.dart';

/// Socket errors that also end the wait: the closing says it.
const _closingCodes = {'replaced', 'insufficient_coins', 'already_in_room'};

/// `/rooms/:id`: the room before its game, over its socket. Going back only
/// closes the page and [PartyRoomKeeper] holds the seat; ✕ leaves the room.
class PartyWaitingPage extends StatefulWidget {
  final String roomId;

  const PartyWaitingPage({super.key, required this.roomId});

  @override
  State<PartyWaitingPage> createState() => _PartyWaitingPageState();
}

class _PartyWaitingPageState extends State<PartyWaitingPage> {
  late final PartyRoomCubit _cubit;
  late final GoRouter _router = GoRouter.of(context);
  final _keeper = getIt<PartyRoomKeeper>();
  bool _listening = false;

  /// The room is over for this page: left, closed, or handed to the game page or
  /// to [PartyRoomKeeper]. The page may still be sliding off the screen.
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _keeper.release();
    final auth = getIt<AuthCubit>().state;
    _cubit = PartyRoomCubit(
      repository: getIt<PartyRepository>(),
      socket: getIt<PartySocket>(),
      roomId: widget.roomId,
      myId: auth is AuthAuthenticated ? auth.userId : '',
    )..enter();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listening) return;
    _listening = true;
    _router.routerDelegate.addListener(_openGame);
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_openGame);
    // Taken off by something else than back (a tapped push): the seat is still
    // theirs, unless the room is already open again.
    final path = currentRoutePath(_router);
    if (!_done &&
        path != PartyRoutes.waiting(widget.roomId) &&
        path != PartyRoutes.game) {
      _keeper.keep(widget.roomId);
    }
    _cubit.close();
    super.dispose();
  }

  /// The game replaces this page, but only once this page is the one on screen
  /// (a push may have opened something over it).
  void _openGame() {
    if (_done ||
        !mounted ||
        _cubit.state.phase != PartyRoomPhase.started ||
        currentRoutePath(_router) != PartyRoutes.waiting(widget.roomId)) {
      return;
    }
    _done = true;
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    _router.pushReplacement(
      PartyRoutes.game,
      extra: PartyGameArgs(widget.roomId),
    );
  }

  void _exit() {
    if (_done || !mounted) return;
    _done = true;
    leavePartyPage(context);
  }

  void _goBack() {
    if (_done || !mounted) return;
    _done = true;
    if (_cubit.state.phase == PartyRoomPhase.waiting) {
      ZToast.show(
        context,
        PartyCopy.seatKept,
        message: PartyCopy.seatKeptBody,
      );
    }
    leavePartyPage(context);
    // Now, not in [dispose]: the way out is animated, and the player may be
    // back in the room before it ends.
    _keeper.keep(widget.roomId);
  }

  /// The question closes with the page's other dialogs when the game starts.
  Future<void> _askLeave() async {
    final leave = await showZDialog<bool>(
      context,
      builder:
          (ctx) => ZFormDialog(
            mood: ZMascotMood.surprised,
            pillText: PartyCopy.leaveRoom,
            pillAccent: ZDialogAccent.coral,
            title: PartyCopy.leaveTitle,
            body: PartyCopy.leaveBody,
            primaryLabel: PartyCopy.stay,
            primaryAccent: ZDialogAccent.teal,
            onPrimary: () => Navigator.of(ctx).pop(false),
            secondaryLabel: PartyCopy.leave,
            onSecondary: () => Navigator.of(ctx).pop(true),
          ),
    );
    if (leave == true && mounted && !_done) _cubit.leave();
  }

  Future<void> _onState(BuildContext context, PartyRoomState state) async {
    if (_done) return;
    switch (state.phase) {
      case PartyRoomPhase.started:
        _openGame();
      case PartyRoomPhase.left:
        _exit();
      case PartyRoomPhase.closed:
        final reason = state.closedReason ?? '';
        if (reason == 'insufficient_coins') {
          // Leave first: the dialog's links open pages, and leaving afterwards
          // would take that page off instead of this one.
          final below =
              Navigator.of(context, rootNavigator: true).overlay!.context;
          final fee = state.room?.settings.fee;
          _exit();
          await showInsufficientCoinsDialog(below, cost: fee);
        } else {
          ZToast.show(context, PartyCopy.closedReason(reason));
          _exit();
        }
      case PartyRoomPhase.connecting:
      case PartyRoomPhase.waiting:
        break;
    }
  }

  void _share(String code) =>
      unawaited(getIt<ShareService>().shareRoomCode(code));

  void _invite() {
    showZDialog<void>(
      context,
      builder:
          (dialogContext) => _InviteHost(
            room: _cubit,
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
    );
  }

  Future<void> _addBots() async {
    final level = await showAiLevelDialog(
      context,
      title: PartyCopy.botLevelTitle,
      startLabel: PartyCopy.botLevelStart,
    );
    // The app's levels are the server's with a prefix (`ai_easy`).
    if (level != null) _cubit.addBots(level.replaceFirst('ai_', ''));
  }

  @override
  Widget build(BuildContext context) {
    final bots = getIt<PartyRepository>().lastConfig.botLevels.isNotEmpty;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack();
      },
      child: MultiBlocListener(
        listeners: [
          BlocListener<PartyRoomCubit, PartyRoomState>(
            bloc: _cubit,
            listenWhen: (a, b) => a.phase != b.phase,
            listener: _onState,
          ),
          BlocListener<PartyRoomCubit, PartyRoomState>(
            bloc: _cubit,
            listenWhen: (a, b) => a.errorSeq != b.errorSeq,
            listener: (context, state) {
              // What closed the room is said by the listener above.
              if (_done || _closingCodes.contains(state.errorCode)) return;
              ZToast.show(
                context,
                state.errorMessage ?? '',
                kind: ZToastKind.error,
              );
            },
          ),
        ],
        child: BlocBuilder<PartyRoomCubit, PartyRoomState>(
          bloc: _cubit,
          builder: (context, state) {
            final view = state.view;
            if (view == null) {
              return PartyLoadingFrame(
                lost: state.link == PartyLink.lost,
                back: true,
                onClose: _goBack,
                onRetry: _cubit.retry,
              );
            }
            return PartyLinkOverlay(
              link: state.link,
              onRetry: _cubit.retry,
              child: PartyWaitingView(
                state: view,
                onBack: _goBack,
                onLeave: _askLeave,
                onShareCode: () => _share(view.code ?? ''),
                onInvite: _invite,
                onStart: _cubit.start,
                onAddBots: bots ? _addBots : null,
                onRemoveBot: _cubit.removeBot,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The friend picker, kept up to date while it is open: it loads the friends,
/// and follows who is in the room and who was invited.
class _InviteHost extends StatefulWidget {
  final PartyRoomCubit room;
  final VoidCallback onClose;

  const _InviteHost({required this.room, required this.onClose});

  @override
  State<_InviteHost> createState() => _InviteHostState();
}

class _InviteHostState extends State<_InviteHost> {
  PartyFriendsStatus _status = PartyFriendsStatus.loading;
  List<FriendModel> _friends = const [];

  /// Sent and not answered yet, so a second tap does nothing.
  final _sending = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _status = PartyFriendsStatus.loading);
    try {
      final friends = await getIt<FriendsRepository>().fetchFriends();
      if (!mounted) return;
      setState(() {
        // `invited` of a friend row is a pending 1v1 challenge, not this room.
        _friends = [for (final f in friends) f.copyWith(invited: false)];
        _status = PartyFriendsStatus.loaded;
      });
    } on FriendsException {
      if (mounted) setState(() => _status = PartyFriendsStatus.failed);
    }
  }

  Future<void> _send(String userId) async {
    setState(() => _sending.add(userId));
    await widget.room.invite([userId]);
    if (mounted) setState(() => _sending.remove(userId));
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<PartyRoomCubit, PartyRoomState>(
      bloc: widget.room,
      builder: (context, state) {
        final room = state.room;
        final players = room?.players ?? const [];
        return PartyInviteDialog(
          status: _status,
          friends: _friends,
          invited: {...state.invited, ..._sending},
          inRoom: {for (final p in players) p.id},
          // A bot gives its seat to whoever comes.
          freeSeats:
              room == null
                  ? 0
                  : room.settings.seats - players.where((p) => !p.bot).length,
          onInvite: _send,
          onClose: widget.onClose,
          onRetry: _load,
        );
      },
    );
  }
}
