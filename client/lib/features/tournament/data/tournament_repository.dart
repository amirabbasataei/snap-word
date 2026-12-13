import 'package:wordchain/features/tournament/data/tournament_models.dart';

/// A tournament call failed. [message] is Persian, ready to show.
class TournamentException implements Exception {
  final String code;
  final String message;

  const TournamentException({required this.code, required this.message});

  @override
  String toString() => message;
}

/// Everything the tournament screens need from the server. The UI and cubits
/// only know this interface; `HttpTournamentRepository` answers it in the app
/// and `MockTournamentRepository` in tests. Every method throws
/// [TournamentException] on failure.
abstract class TournamentRepository {
  /// Every tournament the Tournament tab lists (guests included).
  Future<TournamentOverview> fetchOverview();

  /// One night and the player's place in its registration, or null when there
  /// is no such tournament.
  Future<TournamentRegistration?> fetchRegistration(String id);

  /// Takes a seat (free entry). Returns the updated registration.
  Future<TournamentRegistration> register(String id);

  /// Gives the seat back.
  Future<TournamentRegistration> cancelRegistration(String id);

  /// Joins the waiting list of a full tournament.
  Future<TournamentRegistration> joinWaitingList(String id);

  /// Turns the «یادآوری شروع دور» push on or off.
  Future<TournamentRegistration> setReminder(String id, bool on);

  /// The tournament's bracket, or null when it has not been drawn.
  Future<TournamentBracket?> fetchBracket(String id);

  /// Opens the room of the player's duel in the live round and returns its id.
  Future<String> joinMyMatch(String id);

  /// Claims the champion prize.
  Future<TournamentBracket> claimPrize(String id);
}
