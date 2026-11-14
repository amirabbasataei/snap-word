import 'package:dio/dio.dart';
import 'package:wordchain/core/network/api_endpoints.dart';
import 'package:wordchain/core/utils/error_messages.dart';

class LobbyException implements Exception {
  final String message;
  final String? code;
  const LobbyException(this.message, {this.code});

  bool get isInsufficientCoins => code == 'insufficient_coins';
}

// POST /match/queue's 200 payload — the server has already resolved the
// search by the time this comes back; there is no further "found" signal to
// wait for. Either a room (human pair), or [noOpponent]: nobody turned up in
// time, there is no room, and the player decides about an AI game.
class MatchQueueResult {
  final String roomId;
  final bool isAi;
  final bool noOpponent;

  const MatchQueueResult({
    required this.roomId,
    required this.isAi,
    this.noOpponent = false,
  });
}

class LobbyRepository {
  final Dio _dio;

  LobbyRepository({required Dio dio}) : _dio = dio;

  // Backend note (matchmaking.go): Join() deliberately long-polls, blocking
  // the HTTP response for up to AIFallbackWaitSec+5 (35s) while it waits for
  // a human pairing or the AI fallback to fire. The app-wide Dio instance's
  // 10s receiveTimeout (dio_client.dart) is far too short for this specific
  // call — every non-instant match (i.e. the AI-fallback path this screen's
  // own copy advertises) would otherwise always time out client-side before
  // the server can respond. Override per-request rather than raising the
  // global default, so other endpoints keep failing fast on a real hang.
  static const _joinQueueTimeout = Duration(seconds: 40);

  Future<MatchQueueResult> joinQueue(String mode) async {
    try {
      final response = await _dio.post(
        ApiEndpoints.matchQueue,
        // The server answers `no_opponent` instead of starting an AI game by
        // itself; the lobby asks the player first.
        data: {'mode': mode, 'ask_before_ai': true},
        options: Options(
          receiveTimeout: _joinQueueTimeout,
          sendTimeout: _joinQueueTimeout,
        ),
      );
      final data = response.data['data'] as Map<String, dynamic>;
      if (data['no_opponent'] == true) {
        return const MatchQueueResult(
          roomId: '',
          isAi: false,
          noOpponent: true,
        );
      }
      return MatchQueueResult(
        roomId: data['room_id'] as String,
        isAi: data['is_ai'] as bool? ?? false,
      );
    } on DioException catch (e) {
      final code = apiErrorCode(e);
      throw LobbyException(
        errorMessageFor(code, fallback: joinQueueFailedMessage),
        code: code,
      );
    }
  }

  /// The player said yes to «بازی با حریف هوشمند» after [joinQueue] found
  /// nobody: opens a room with an AI opponent. No entry fee.
  Future<MatchQueueResult> startAiMatch(String mode) async {
    try {
      final response = await _dio.post(
        ApiEndpoints.matchAi,
        data: {'mode': mode},
      );
      final data = response.data['data'] as Map<String, dynamic>;
      return MatchQueueResult(roomId: data['room_id'] as String, isAi: true);
    } on DioException catch (e) {
      final code = apiErrorCode(e);
      throw LobbyException(
        errorMessageFor(code, fallback: joinQueueFailedMessage),
        code: code,
      );
    }
  }

  Future<void> cancelQueue() async {
    try {
      await _dio.delete(ApiEndpoints.matchQueue);
    } on DioException catch (_) {
      // Best-effort cancellation; ignore errors
    }
  }
}
