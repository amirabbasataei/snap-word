part of 'friends_cubit.dart';

abstract class FriendsState extends Equatable {
  const FriendsState();

  @override
  List<Object?> get props => [];
}

class FriendsInitial extends FriendsState {
  const FriendsInitial();
}

class FriendsLoading extends FriendsState {
  const FriendsLoading();
}

class FriendsLoaded extends FriendsState {
  final List<FriendModel> friends;
  final List<PendingRequest> pendingRequests;
  final List<PendingChallenge> pendingChallenges;

  /// Friends a challenge was sent to a moment ago (see
  /// `GameConstants.friendInviteSentSec`): their row says «دعوت شد».
  final Set<String> invited;
  final String? actionError;

  const FriendsLoaded({
    required this.friends,
    required this.pendingRequests,
    required this.pendingChallenges,
    this.invited = const {},
    this.actionError,
  });

  FriendsLoaded copyWith({
    List<FriendModel>? friends,
    Set<String>? invited,
    String? actionError,
  }) => FriendsLoaded(
    friends: friends ?? this.friends,
    pendingRequests: pendingRequests,
    pendingChallenges: pendingChallenges,
    invited: invited ?? this.invited,
    actionError: actionError,
  );

  @override
  List<Object?> get props => [
    friends,
    pendingRequests,
    pendingChallenges,
    invited,
    actionError,
  ];
}

class FriendActionSuccess extends FriendsState {
  final String message;

  const FriendActionSuccess(this.message);

  @override
  List<Object?> get props => [message];
}

class ChallengAccepted extends FriendsState {
  final String roomId;
  final String mode;
  final String? opponentName;

  const ChallengAccepted({
    required this.roomId,
    required this.mode,
    this.opponentName,
  });

  @override
  List<Object?> get props => [roomId, mode, opponentName];
}

/// A friends action was blocked by a coin shortfall (challenge entry fee).
class FriendsInsufficientCoins extends FriendsState {
  const FriendsInsufficientCoins();
}

class FriendsError extends FriendsState {
  final String message;

  const FriendsError(this.message);

  @override
  List<Object?> get props => [message];
}
