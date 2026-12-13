part of 'leaderboard_cubit.dart';

/// The board's tabs, in the order they are laid out from the right: all time ·
/// this week · challenge · friends. [allTime] is the one the board opens on.
/// [daily] is the Daily Challenge board, shown per type (variant).
enum BoardTab { allTime, weekly, daily, friends }

/// What the board shows. Tabs load on their own: [boards] holds every result
/// fetched so far, [errors] the tabs whose first load failed (nothing to keep
/// on screen), [loading] the tabs waiting on their first result.
class LeaderboardState extends Equatable {
  final BoardTab tab;
  final Map<BoardTab, LeaderboardResult> boards;
  final Map<BoardTab, String> errors;
  final Set<BoardTab> loading;
  final String currentUserId;

  /// Which Daily Challenge type the «چالش» tab shows (1 classic «حرف اول»,
  /// 2 «حرف دوم», 3 «حرف سوم»). `boards[BoardTab.daily]` always holds this
  /// type's board; [dailyBoards] remembers every type fetched so far.
  final int dailyVariant;
  final Map<int, LeaderboardResult> dailyBoards;

  const LeaderboardState({
    required this.currentUserId,
    this.tab = BoardTab.allTime,
    this.boards = const {},
    this.errors = const {},
    this.loading = const {},
    this.dailyVariant = 1,
    this.dailyBoards = const {},
  });

  LeaderboardResult? get current => boards[tab];

  /// The player's premium avatar, from whichever board reported it (the daily
  /// board does not).
  String? get selfAvatarId {
    for (final b in boards.values) {
      if (b.playerAvatarId != null) return b.playerAvatarId;
    }
    return null;
  }

  LeaderboardState copyWith({
    BoardTab? tab,
    Map<BoardTab, LeaderboardResult>? boards,
    Map<BoardTab, String>? errors,
    Set<BoardTab>? loading,
    int? dailyVariant,
    Map<int, LeaderboardResult>? dailyBoards,
  }) => LeaderboardState(
    currentUserId: currentUserId,
    tab: tab ?? this.tab,
    boards: boards ?? this.boards,
    errors: errors ?? this.errors,
    loading: loading ?? this.loading,
    dailyVariant: dailyVariant ?? this.dailyVariant,
    dailyBoards: dailyBoards ?? this.dailyBoards,
  );

  @override
  List<Object?> get props => [
    tab,
    boards,
    errors,
    loading,
    currentUserId,
    dailyVariant,
    dailyBoards,
  ];
}
