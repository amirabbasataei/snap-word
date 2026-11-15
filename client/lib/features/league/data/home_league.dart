import 'package:equatable/equatable.dart';
import 'package:wordchain/features/league/data/league_models.dart';

/// The three looks of the Home league button (canvas 21p / 21q / 21r).
enum HomeLeagueMode {
  /// A league is coming and the player is not in it (coral dot, countdown).
  soon,

  /// The player holds a seat or is in the draw (teal check, countdown).
  registered,

  /// A round is being played (coral «زنده · دور N» pill).
  live,
}

/// What the Home button shows and where it goes, derived from the real
/// registration (`LeagueRegistration`) and nothing else.
class HomeLeagueModule extends Equatable {
  final HomeLeagueMode mode;

  /// The next round's start (the pill counts down to it); null while live.
  final DateTime? countdownTo;

  /// 1-based number of the round being played, while live.
  final int? round;

  /// `/league/register` or `/league/bracket`.
  final String route;

  const HomeLeagueModule({
    required this.mode,
    required this.route,
    this.countdownTo,
    this.round,
  });

  static const registerRoute = '/league/register';
  static const bracketRoute = '/league/bracket';

  /// Null when Home should show its usual «حریف هوشمند»: no league, or one
  /// that is over (finished, or between nothing and nothing).
  static HomeLeagueModule? from(LeagueRegistration r, DateTime now) {
    final e = r.edition;
    final inDraw = r.mySeat != null;

    if (r.status == LeagueRegistrationStatus.closed) {
      final live = r.liveRound;
      if (live != null) {
        return HomeLeagueModule(
          mode: HomeLeagueMode.live,
          round: LeagueRoundKind.values.indexOf(live) + 1,
          route: bracketRoute,
        );
      }
      // Drawn, or between two rounds: count down to the next one.
      final next = _nextRound(e, now);
      if (next == null) return null;
      return HomeLeagueModule(
        mode: inDraw ? HomeLeagueMode.registered : HomeLeagueMode.soon,
        countdownTo: next,
        route: bracketRoute,
      );
    }

    final drawn =
        !now.isBefore(
          e.startsAt.subtract(Duration(minutes: e.drawMinutesBefore)),
        );
    return HomeLeagueModule(
      mode:
          r.status == LeagueRegistrationStatus.registered
              ? HomeLeagueMode.registered
              : HomeLeagueMode.soon,
      countdownTo: e.startsAt,
      route:
          r.status == LeagueRegistrationStatus.registered && drawn
              ? bracketRoute
              : registerRoute,
    );
  }

  static DateTime? _nextRound(LeagueEdition e, DateTime now) {
    for (final round in e.rounds) {
      if (round.startsAt.isAfter(now)) return round.startsAt;
    }
    return null;
  }

  @override
  List<Object?> get props => [mode, countdownTo, round, route];
}
