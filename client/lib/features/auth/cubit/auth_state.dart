part of 'auth_cubit.dart';

abstract class AuthState extends Equatable {
  const AuthState();

  @override
  List<Object?> get props => [];
}

class AuthInitial extends AuthState {
  const AuthInitial();
}

class AuthLoading extends AuthState {
  const AuthLoading();
}

class AuthGuest extends AuthState {
  const AuthGuest();
}

class AuthAuthenticated extends AuthState {
  final String userId;
  final String username;
  final int coins;

  /// False for an account made with a username alone: it plays online like any
  /// other, but buying coins or a subscription first asks for a phone number.
  final bool hasPhone;

  const AuthAuthenticated({
    required this.userId,
    required this.username,
    this.coins = 0,
    this.hasPhone = true,
  });

  AuthAuthenticated copyWith({int? coins, String? username}) =>
      AuthAuthenticated(
        userId: userId,
        username: username ?? this.username,
        coins: coins ?? this.coins,
        hasPhone: hasPhone,
      );

  @override
  List<Object?> get props => [userId, username, coins, hasPhone];
}

class AuthError extends AuthState {
  final String message;

  const AuthError(this.message);

  @override
  List<Object?> get props => [message];
}
