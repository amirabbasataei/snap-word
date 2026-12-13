import 'package:equatable/equatable.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/data/tournament_routes.dart';

/// The three looks of the Home tournament button (canvas 21p / 21q / 21r).
enum HomeTournamentMode {
  /// A tournament is coming and the player is not in it (coral dot, countdown).
  soon,

  /// The player holds a seat or is in the draw (teal check, countdown).
  registered,

  /// A round is being played (coral «زنده · دور N» pill).
  live,
}

/// What the Home button shows and where it goes, derived from the tournament
/// list and nothing else.
class HomeTournamentModule extends Equatable {
  final HomeTournamentMode mode;

  /// The next round's start (the pill counts down to it); null while live.
  final DateTime? countdownTo;

  /// 1-based number of the round being played, while live.
  final int? round;

  /// The tournament's details page or its bracket.
  final String route;

  const HomeTournamentModule({
    required this.mode,
    required this.route,
    this.countdownTo,
    this.round,
  });

  /// The button for the open tournaments (earliest first): the first one the
  /// player is in, else the first one worth showing; null for none.
  static HomeTournamentModule? pick(
    List<TournamentSummary> active,
    DateTime now,
  ) {
    for (final t in active.where((t) => t.mySeat != null)) {
      final m = from(t, now);
      if (m != null) return m;
    }
    for (final t in active) {
      final m = from(t, now);
      if (m != null) return m;
    }
    return null;
  }

  /// Null when this tournament has nothing to count down to any more.
  static HomeTournamentModule? from(TournamentSummary t, DateTime now) {
    final e = t.edition;
    final inDraw = t.mySeat != null;

    if (t.status == TournamentRegistrationStatus.finished) return null;

    if (t.status == TournamentRegistrationStatus.closed) {
      final live = t.liveRound;
      if (live != null) {
        return HomeTournamentModule(
          mode: HomeTournamentMode.live,
          round: e.rounds.indexWhere((r) => r.size == live) + 1,
          route: TournamentRoutes.bracket(e.id),
        );
      }
      // Drawn, or between two rounds: count down to the next one.
      final next = _nextRound(e, now);
      if (next == null) return null;
      return HomeTournamentModule(
        mode: inDraw ? HomeTournamentMode.registered : HomeTournamentMode.soon,
        countdownTo: next,
        route: TournamentRoutes.bracket(e.id),
      );
    }

    final drawn =
        !now.isBefore(
          e.startsAt.subtract(Duration(minutes: e.drawMinutesBefore)),
        );
    final registered = t.status == TournamentRegistrationStatus.registered;
    return HomeTournamentModule(
      mode:
          registered ? HomeTournamentMode.registered : HomeTournamentMode.soon,
      countdownTo: e.startsAt,
      route:
          registered && drawn
              ? TournamentRoutes.bracket(e.id)
              : TournamentRoutes.detail(e.id),
    );
  }

  static DateTime? _nextRound(TournamentEdition e, DateTime now) {
    for (final round in e.rounds) {
      if (round.startsAt.isAfter(now)) return round.startsAt;
    }
    return null;
  }

  @override
  List<Object?> get props => [mode, countdownTo, round, route];
}
