import 'package:wordchain/features/league/data/league_models.dart';

/// A league call failed. [message] is Persian, ready to show.
class LeagueException implements Exception {
  final String code;
  final String message;

  const LeagueException({required this.code, required this.message});

  @override
  String toString() => message;
}

/// Everything the league screens need from the server. The UI and cubits only
/// know this interface; today `MockLeagueRepository` answers it, the real
/// REST/socket implementation replaces it in `injection.dart` without any UI
/// change. Every method throws [LeagueException] on failure.
abstract class LeagueRepository {
  /// The current league night and the player's place in the registration, or
  /// null when no league is scheduled.
  Future<LeagueRegistration?> fetchRegistration();

  /// Takes a seat (free entry). Returns the updated registration.
  Future<LeagueRegistration> register();

  /// Gives the seat back.
  Future<LeagueRegistration> cancelRegistration();

  /// Joins the waiting list of a full league.
  Future<LeagueRegistration> joinWaitingList();

  /// Turns the «یادآوری شروع دور» push on or off.
  Future<LeagueRegistration> setReminder(bool on);

  /// The bracket of the running (or just finished) league, or null when none
  /// has been drawn yet.
  Future<LeagueBracket?> fetchBracket();

  /// Opens the room of the player's duel in the live round and returns its id.
  Future<String> joinMyMatch();

  /// Claims the champion prize.
  Future<LeagueBracket> claimPrize();
}
