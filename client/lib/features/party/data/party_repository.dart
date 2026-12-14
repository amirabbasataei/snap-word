import 'package:dio/dio.dart';
import 'package:wordchain/core/utils/error_messages.dart';
import 'package:wordchain/features/party/data/party_config.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';

class PartyException implements Exception {
  final String code;
  final String message;

  const PartyException(this.code, this.message);

  bool get isInsufficientCoins => code == 'insufficient_coins';
  bool get isDisabled => code == 'rooms_disabled';

  @override
  String toString() => message;
}

/// `/api/v1/rooms*`. Every failure is a [PartyException] with Persian text.
class PartyRepository {
  final Dio _dio;

  PartyRepository({required Dio dio}) : _dio = dio;

  static const _base = '/api/v1/rooms';

  PartyConfig _lastConfig = PartyConfig.fallback;

  /// The last config the server answered with, else [PartyConfig.fallback].
  PartyConfig get lastConfig => _lastConfig;

  /// A server without rooms (404) is closed rooms, not an error.
  Future<PartyConfig> config() async {
    try {
      return _lastConfig = await _call(
        () => _dio.get('$_base/config'),
        PartyConfig.fromJson,
        fallback: loadRoomsFailedMessage,
        orElse: (e) => e.response?.statusCode == 404,
      );
    } on _NoRoomsRoute {
      return _lastConfig = PartyConfig.fallback;
    }
  }

  Future<PartyRoomList> list() => _call(
    () => _dio.get(_base),
    PartyRoomList.fromJson,
    fallback: loadRoomsFailedMessage,
  );

  /// The room the player sits in, or null.
  Future<PartyRoomRef?> mine() => _call(
    () => _dio.get('$_base/mine'),
    (data) {
      final room = data['room'] as Map<String, dynamic>?;
      return room == null ? null : PartyRoomRef.fromJson(room);
    },
    fallback: loadRoomsFailedMessage,
  );

  Future<PartyRoomRef> create(PartySettings settings) => _room(
    () => _dio.post(_base, data: partySettingsToJson(settings)),
    createRoomFailedMessage,
  );

  Future<PartyRoomRef> quickJoin() =>
      _room(() => _dio.post('$_base/quick-join'), joinRoomFailedMessage);

  Future<PartyRoomRef> joinByCode(String code) => _room(
    () => _dio.post('$_base/join', data: {'code': code}),
    joinRoomFailedMessage,
  );

  /// A public room, or one the player was invited to.
  Future<PartyRoomRef> join(String roomId) =>
      _room(() => _dio.post('$_base/$roomId/join'), joinRoomFailedMessage);

  /// Host only. Answers who counts as invited (friends not already seated).
  Future<List<String>> invite(String roomId, List<String> userIds) => _call(
    () => _dio.post('$_base/$roomId/invite', data: {'user_ids': userIds}),
    (data) => (data['invited'] as List).cast<String>(),
    fallback: inviteRoomFailedMessage,
  );

  Future<PartyRoomRef> _room(
    Future<Response<dynamic>> Function() request,
    String fallback,
  ) => _call(request, PartyRoomRef.fromJson, fallback: fallback);

  Future<T> _call<T>(
    Future<Response<dynamic>> Function() request,
    T Function(Map<String, dynamic> data) parse, {
    required String fallback,
    bool Function(DioException e)? orElse,
  }) async {
    try {
      final response = await request();
      return parse(response.data['data'] as Map<String, dynamic>);
    } on DioException catch (e) {
      if (orElse?.call(e) ?? false) throw const _NoRoomsRoute();
      final code = apiErrorCode(e);
      throw PartyException(code, errorMessageFor(code, fallback: fallback));
    } catch (_) {
      // Not the JSON we expect (a captive portal, a proxy's page).
      throw PartyException(unknownErrorCode, fallback);
    }
  }
}

class _NoRoomsRoute implements Exception {
  const _NoRoomsRoute();
}
