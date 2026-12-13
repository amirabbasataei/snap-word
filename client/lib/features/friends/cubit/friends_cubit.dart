import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/services/websocket_service.dart';
import 'package:wordchain/features/friends/data/friends_repository.dart';
import 'package:wordchain/core/utils/error_messages.dart';

part 'friends_state.dart';

class FriendsCubit extends Cubit<FriendsState> {
  final FriendsRepository _repo;

  /// [accepted] emits the id of a friend who accepted our challenge; their
  /// «دعوت شد» mark is dropped then, since that invitation is spent. A decline
  /// arrives as `friends_changed`, and the reload drops the mark.
  ///
  /// [socket] keeps the list live: `presence` flips a friend's online dot and «در حال بازی»,
  /// `friends_changed` (someone accepted / removed us) and every socket
  /// (re)connect reload the list, since events missed while offline are never
  /// replayed.
  FriendsCubit({
    required FriendsRepository repository,
    Stream<String>? accepted,
    UserSocketService? socket,
  }) : _repo = repository,
       super(const FriendsInitial()) {
    _acceptedSub = accepted?.listen(_clearInvited);
    if (socket != null) {
      _socketSubs
        ..add(socket.events.listen(_onSocketEvent))
        ..add(socket.connected.listen((_) => load(silent: true)));
    }
  }

  StreamSubscription<String>? _acceptedSub;
  final List<StreamSubscription<dynamic>> _socketSubs = [];

  void _onSocketEvent(WebSocketEvent e) {
    if (isClosed) return;
    switch (e.type) {
      case 'presence':
        final id = e.data['user_id'];
        final online = e.data['online'] == true;
        // A friend who is playing is online by definition; `playing` is absent
        // from an older server's event.
        final playing = online && e.data['playing'] == true;
        final current = state;
        if (id is! String || current is! FriendsLoaded) return;
        if (!current.friends.any(
          (f) => f.userId == id && (f.online != online || f.playing != playing),
        )) {
          return;
        }
        emit(
          current.copyWith(
            friends: [
              for (final f in current.friends)
                f.userId == id
                    ? f.copyWith(online: online, playing: playing)
                    : f,
            ],
          ),
        );
      case 'friends_changed':
        load(silent: true);
    }
  }

  bool _hasLoaded = false;


  /// [silent] reloads in the background: no spinner, and a failure keeps
  /// whatever is already on screen.
  Future<void> load({bool silent = false}) async {
    final quiet = silent && _hasLoaded;
    if (!quiet) emit(const FriendsLoading());
    try {
      final results = await Future.wait([
        _repo.fetchFriends(),
        _repo.fetchPendingRequests(),
        _repo.fetchPendingChallenges(),
      ]);
      final friends = results[0] as List<FriendModel>;
      final requests = results[1] as List<PendingRequest>;
      final rawChallenges = results[2] as List<PendingChallenge>;

      // Enrich challenge challenger names using the friends list.
      final friendMap = {for (final f in friends) f.userId: f.username};
      final challenges =
          rawChallenges.map((c) {
            final name = friendMap[c.challengerId];
            return name != null
                ? PendingChallenge(
                  id: c.id,
                  challengerId: c.challengerId,
                  challengerUsername: name,
                  mode: c.mode,
                  expiresAt: c.expiresAt,
                )
                : c;
          }).toList();

      emit(
        FriendsLoaded(
          friends: friends,
          pendingRequests: requests,
          pendingChallenges: challenges,
          invited: {
            for (final f in friends)
              if (f.invited) f.userId,
          },
        ),
      );
      _hasLoaded = true;
    } on FriendsException catch (e) {
      if (!quiet) emit(FriendsError(e.message));
    } catch (_) {
      if (!quiet) emit(const FriendsError(loadFriendsFailedMessage));
    }
  }


  /// Keeps the loaded list on screen and surfaces the failure as a toast; a
  /// coin shortfall gets its own state so the screen can show the earn-coins
  /// dialog instead.
  void _emitActionError(FriendsException e) {
    if (e.code == 'insufficient_coins') {
      emit(const FriendsInsufficientCoins());
      load(silent: true);
      return;
    }
    final message = e.message;
    final current = state;
    if (current is FriendsLoaded) {
      // A repeat of the same failure must still be a state change, or the
      // listener never shows its toast a second time.
      if (current.actionError == message) emit(current.copyWith());
      emit(current.copyWith(actionError: message));
    } else {
      emit(FriendsError(message));
    }
  }

  Future<void> sendFriendRequest(String username) async {
    try {
      await _repo.sendFriendRequest(username);
      emit(FriendActionSuccess(friendRequestSentMessage(username)));
      await load(silent: true);
    } on FriendsException catch (e) {
      _emitActionError(e);
    }
  }

  Future<void> respondToRequest(String requesterId, bool accept) async {
    try {
      await _repo.respondToRequest(requesterId, accept);
      await load(silent: true);
    } on FriendsException catch (e) {
      _emitActionError(e);
    }
  }

  Future<void> respondToChallenge(
    String challengeId,
    bool accept,
    String mode, {
    String? opponentName,
  }) async {
    try {
      final roomId = await _repo.respondToChallenge(challengeId, accept);
      if (accept && roomId != null) {
        emit(
          ChallengAccepted(
            roomId: roomId,
            mode: mode,
            opponentName: opponentName,
          ),
        );
      }
      // ChallengAccepted is a one-shot navigation signal; restore the list
      // so the tab isn't blank when the player comes back (e.g. cancels).
      await load(silent: true);
    } on FriendsException catch (e) {
      _emitActionError(e);
    }
  }

  Future<void> removeFriend(String friendId) async {
    try {
      await _repo.removeFriend(friendId);
      await load(silent: true);
    } on FriendsException catch (e) {
      _emitActionError(e);
    }
  }

  Future<void> sendChallenge(String friendId, String mode) async {
    try {
      await _repo.sendChallenge(friendId, mode);
      _markInvited(friendId);
      emit(const FriendActionSuccess(challengeSentMessage));
      await load(silent: true);
    } on FriendsException catch (e) {
      if (e.code == 'challenge_already_sent') _markInvited(friendId);
      _emitActionError(e);
    }
  }

  void _clearInvited(String friendId) {
    final current = state;
    if (isClosed || current is! FriendsLoaded) return;
    if (!current.invited.contains(friendId)) return;
    emit(current.copyWith(invited: {...current.invited}..remove(friendId)));
  }

  void _markInvited(String friendId) {
    final current = state;
    if (isClosed || current is! FriendsLoaded) return;
    emit(current.copyWith(invited: {...current.invited, friendId}));
  }

  @override
  Future<void> close() {
    _acceptedSub?.cancel();
    for (final sub in _socketSubs) {
      sub.cancel();
    }
    return super.close();
  }
}
