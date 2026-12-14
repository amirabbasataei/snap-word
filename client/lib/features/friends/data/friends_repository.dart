import 'dart:async';

import 'package:dio/dio.dart';
import 'package:wordchain/core/network/api_endpoints.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/core/services/analytics_service.dart';

class FriendsException implements Exception {
  final String code;
  final String message;

  const FriendsException({required this.code, required this.message});

  @override
  String toString() => 'FriendsException($code): $message';
}

class FriendModel {
  final String userId;
  final String username;
  final int weeklyScore;

  /// The friend's premium avatar, when they have one. `GET /friends` does not
  /// send it; it comes from the friends leaderboard row, which the server fills
  /// from active perks only (so a lapsed subscription has none).
  final String? avatarId;

  /// Has the app open right now (the server's user socket). Kept live by the
  /// `presence` event; a stale value only lasts until the next reload.
  final bool online;

  /// In a running 1v1 match right now (server: seated in an active room). Only
  /// ever true together with [online]; solo, vs-AI and Daily games are on-device
  /// and never show up here.
  final bool playing;

  /// My challenge to them is still unanswered (server), so no second one can be
  /// sent. Read when the list loads.
  final bool invited;

  const FriendModel({
    required this.userId,
    required this.username,
    required this.weeklyScore,
    this.avatarId,
    this.online = false,
    this.playing = false,
    this.invited = false,
  });

  FriendModel copyWith({bool? online, bool? playing, bool? invited}) =>
      FriendModel(
        userId: userId,
        username: username,
        weeklyScore: weeklyScore,
        avatarId: avatarId,
        online: online ?? this.online,
        playing: playing ?? this.playing,
        invited: invited ?? this.invited,
      );

  factory FriendModel.fromJson(
    Map<String, dynamic> json, {
    int weeklyScore = 0,
    String? avatarId,
  }) => FriendModel(
    userId: json['user_id'] as String,
    username: json['username'] as String,
    weeklyScore: weeklyScore,
    avatarId: avatarId == null || avatarId.isEmpty ? null : avatarId,
    online: json['online'] == true,
    playing: json['online'] == true && json['playing'] == true,
    invited: json['invited'] == true,
  );
}

class PendingRequest {
  final String requesterId;
  final String username;

  const PendingRequest({required this.requesterId, required this.username});

  factory PendingRequest.fromJson(Map<String, dynamic> json) => PendingRequest(
    requesterId: json['requester_id'] as String,
    username: json['username'] as String,
  );
}

class PendingChallenge {
  final String id;
  final String challengerId;
  final String challengerUsername;
  final String mode;
  final DateTime expiresAt;

  const PendingChallenge({
    required this.id,
    required this.challengerId,
    required this.challengerUsername,
    required this.mode,
    required this.expiresAt,
  });

  factory PendingChallenge.fromJson(
    Map<String, dynamic> json, {
    String? challengerUsername,
  }) => PendingChallenge(
    id: json['id'] as String,
    challengerId: json['challenger_id'] as String,
    challengerUsername:
        challengerUsername ??
        json['challenger_username'] as String? ??
        json['challenger_id'] as String,
    mode: json['mode'] as String,
    expiresAt: DateTime.parse(json['expires_at'] as String),
  );
}

class FriendsRepository {
  final Dio _dio;

  FriendsRepository({required Dio dio}) : _dio = dio;

  Future<List<FriendModel>> fetchFriends() async {
    try {
      final friendsResp = await _dio.get(ApiEndpoints.friends);
      final friendList = (friendsResp.data['data'] as List<dynamic>?) ?? [];

      // Fetch friends leaderboard scores
      final scoreMap = <String, int>{};
      final avatarMap = <String, String>{};
      try {
        final lbResp = await _dio.get(
          ApiEndpoints.leaderboard,
          queryParameters: {'type': 'friends', 'limit': 100},
        );
        final entries =
            (lbResp.data['data']?['entries'] as List<dynamic>?) ?? [];
        for (final e in entries) {
          final m = e as Map<String, dynamic>;
          final id = m['user_id'] as String;
          scoreMap[id] = (m['score'] as num?)?.toInt() ?? 0;
          final avatar = m['avatar_id'];
          if (avatar is String && avatar.isNotEmpty) avatarMap[id] = avatar;
        }
      } catch (_) {
        // Scores and avatars unavailable — show 0 and the initial
      }

      return friendList
          .map(
            (e) => FriendModel.fromJson(
              e as Map<String, dynamic>,
              weeklyScore: scoreMap[e['user_id'] as String] ?? 0,
              avatarId: avatarMap[e['user_id'] as String],
            ),
          )
          .toList();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<PendingRequest>> fetchPendingRequests() async {
    try {
      final response = await _dio.get(ApiEndpoints.friendsRequests);
      final list = (response.data['data'] as List<dynamic>?) ?? [];
      return list
          .map((e) => PendingRequest.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<PendingChallenge>> fetchPendingChallenges() async {
    try {
      final response = await _dio.get(ApiEndpoints.challengesPending);
      final list = (response.data['data'] as List<dynamic>?) ?? [];
      return list
          .map((e) => PendingChallenge.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> sendFriendRequest(String username) async {
    try {
      await _dio.post(
        ApiEndpoints.friendsRequest,
        data: {'username': username},
      );
      trackEvent(AnalyticsEvent.friendRequest);
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> respondToRequest(String requesterId, bool accept) async {
    try {
      await _dio.post(
        ApiEndpoints.friendsRespond,
        data: {
          'requester_id': requesterId,
          'action': accept ? 'accept' : 'decline',
        },
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> removeFriend(String friendId) async {
    try {
      await _dio.delete(ApiEndpoints.removeFriend(friendId));
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  /// Throws `challenge_already_sent` when an earlier invitation to this player
  /// is still unanswered (the server then sends nothing).
  Future<String?> sendChallenge(String friendId, String mode) async {
    try {
      final response = await _dio.post(
        ApiEndpoints.challenges,
        data: {'challenged_id': friendId, 'mode': mode},
      );
      if (response.data['data']?['already_sent'] == true) {
        throw FriendsException(
          code: 'challenge_already_sent',
          message: errorMessageFor('challenge_already_sent'),
        );
      }
      trackEvent(AnalyticsEvent.challengeSent, {'mode': mode});
      return response.data['data']?['id'] as String?;
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  final _accepted = StreamController<String>.broadcast();

  /// User ids of friends who accepted a challenge this user sent, so the
  /// Friends tab can re-enable their «دعوت به بازی» button.
  Stream<String> get challengeAccepted => _accepted.stream;

  void notifyChallengeAccepted(String friendId) => _accepted.add(friendId);

  /// Accepted challenges this user sent whose room is waiting for them.
  /// Returns `(challengeId, roomId, mode)` records; empty on any failure.
  Future<
    List<
      ({
        String id,
        String roomId,
        String mode,
        String? opponent,
        String? challengedId,
      })
    >
  >
  fetchJoinableChallenges() async {
    try {
      final response = await _dio.get(ApiEndpoints.challengesJoinable);
      final list = (response.data['data'] as List?) ?? const [];
      return [
        for (final c in list.cast<Map<String, dynamic>>())
          if (c['room_id'] != null)
            (
              id: c['id'] as String,
              roomId: c['room_id'] as String,
              mode: c['mode'] as String,
              opponent: c['challenged_username'] as String?,
              challengedId: c['challenged_id'] as String?,
            ),
      ];
    } on DioException {
      return const [];
    }
  }

  Future<String?> respondToChallenge(String challengeId, bool accept) async {
    try {
      final response = await _dio.post(
        ApiEndpoints.respondChallenge(challengeId),
        data: {'action': accept ? 'accept' : 'decline'},
      );
      return response.data['data']?['room_id'] as String?;
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  FriendsException _mapError(DioException e) {
    final code = apiErrorCode(e);
    return FriendsException(code: code, message: errorMessageFor(code));
  }
}
