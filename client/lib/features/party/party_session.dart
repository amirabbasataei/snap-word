import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/services/analytics_service.dart';
import 'package:wordchain/core/services/audio_service.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/widgets/insufficient_coins_dialog.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/messages/cubit/messages_cubit.dart';
import 'package:wordchain/features/party/data/party_invites.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/data/party_socket.dart';
import 'package:wordchain/features/party/party_room_keeper.dart';
import 'package:wordchain/features/party/view/party_tab_page.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

/// Takes an invitation: joins its room and opens the waiting room. False when
/// the invitation still stands (not enough coins, sitting somewhere else, no
/// network), so its card should stay. [overlay] is for a caller whose context
/// is the overlay's own, which has none above it.
Future<bool> acceptPartyInvite(
  BuildContext context,
  PartyInvite invite,
  PartyRepository repository, {
  OverlayState? overlay,
}) async {
  final router = GoRouter.of(context);
  final toasts = overlay ?? Overlay.of(context, rootOverlay: true);
  try {
    final ref = await repository.join(invite.roomId);
    trackEvent(AnalyticsEvent.roomJoin, {'via': 'invite'});
    openPartyRoom(router, ref);
    return true;
  } on PartyException catch (e) {
    if (e.isInsufficientCoins) {
      if (context.mounted) {
        await showInsufficientCoinsDialog(context, cost: invite.fee);
      }
      return false;
    }
    ZToast.showOn(toasts, e.message, kind: ZToastKind.error);
    // The room is over for this invitation.
    return const {
      'room_not_found',
      'room_full',
      'room_started',
      'rooms_disabled',
    }.contains(e.code);
  }
}

/// The group rooms' app-wide wiring: invitations from the user socket, and the
/// room socket closing when the account changes.
class PartySession {
  PartySession({
    required UserSocketService userSocket,
    required AuthState initialAuth,
    required Stream<AuthState> authChanges,
    required PartySocket socket,
    required PartyRoomKeeper keeper,
    required PartyRepository repository,
    required MessagesCubit messages,
    required GoRouter router,
    required OverlayState? Function() overlay,
    DateTime Function() now = DateTime.now,
  }) : _userSocket = userSocket,
       _authChanges = authChanges,
       _user = _userId(initialAuth),
       _socket = socket,
       _keeper = keeper,
       _repository = repository,
       _messages = messages,
       _router = router,
       _overlay = overlay,
       _now = now;

  /// A push about an invitation this soon after the socket's is the same one.
  static const pushEchoWindow = Duration(seconds: 30);

  final UserSocketService _userSocket;
  final Stream<AuthState> _authChanges;
  final PartySocket _socket;
  final PartyRoomKeeper _keeper;
  final PartyRepository _repository;
  final MessagesCubit _messages;
  final GoRouter _router;
  final OverlayState? Function() _overlay;
  final DateTime Function() _now;

  String? _user;
  DateTime? _invitedAt;
  final List<StreamSubscription<dynamic>> _subs = [];

  static String? _userId(AuthState s) =>
      s is AuthAuthenticated ? s.userId : null;

  void start() {
    _subs
      ..add(_authChanges.map(_userId).listen(_onAccount))
      ..add(_userSocket.roomInvites.listen(_onInvite));
  }

  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  /// Signing out (or into another account) leaves the old account's room
  /// socket behind; the server then counts that player as away.
  void _onAccount(String? user) {
    if (user == _user) return;
    final had = _user != null;
    _user = user;
    if (!had) return;
    _keeper.release();
    _socket.disconnect();
    _messages.clearRoomInvites();
  }

  void _onInvite(PartyInvite invite) {
    _invitedAt = _now();
    _messages.addRoomInvite(invite);
    // Over a running game it waits behind the bell, like a push.
    final overlay = _overlay();
    if (overlay == null || isInGameRoute(_router)) return;
    Sfx.play(Sound.toast);
    ZToast.showOn(
      overlay,
      PartyCopy.invitedYou(invite.hostName),
      message: PartyCopy.inviteDetail(invite.mode, invite.fee),
      duration: const Duration(seconds: 8),
      actionLabel: PartyCopy.inviteAccept,
      onAction: () {
        if (overlay.mounted) unawaited(_accept(overlay, invite));
      },
    );
  }

  Future<void> _accept(OverlayState overlay, PartyInvite invite) async {
    final accepted = await acceptPartyInvite(
      overlay.context,
      invite,
      _repository,
      overlay: overlay,
    );
    if (accepted) _messages.removeRoomInvite(invite.roomId);
  }

  /// Whether a foreground push only repeats an invitation the socket already
  /// showed (it would replace the toast that has the join button).
  bool isInvitePush(String? title) {
    final at = _invitedAt;
    return title == PartyCopy.invitePushTitle &&
        at != null &&
        _now().difference(at) < pushEchoWindow;
  }
}
