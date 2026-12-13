/// Router locations of the tournament pages.
abstract final class TournamentRoutes {
  /// The Tournament tab.
  static const list = '/tournaments';

  static const detailPattern = '/tournaments/:id';
  static const bracketPattern = '/tournaments/:id/bracket';

  static String detail(String id) => '$list/$id';
  static String bracket(String id) => '$list/$id/bracket';
}
