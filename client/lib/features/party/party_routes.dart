/// The group rooms' routes. `/rooms` is the second bottom-bar tab; the other two
/// are pushed over the shell and need an account.
abstract final class PartyRoutes {
  static const list = '/rooms';
  static const waitingPattern = '/rooms/:id';

  /// The running game and its result; [isGamePath] treats it like `/game`.
  static const game = '/party-game';

  static String waiting(String roomId) => '/rooms/$roomId';
}

/// `extra` of [PartyRoutes.game].
class PartyGameArgs {
  final String roomId;

  const PartyGameArgs(this.roomId);
}
