import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/core/network/api_endpoints.dart';
import 'package:wordchain/core/services/eitaa/eitaa_web_app.dart';
import 'package:wordchain/core/services/user_socket_service.dart'
    show jwtSecondsLeft;
import 'package:wordchain/core/utils/error_messages.dart';

class AuthException implements Exception {
  final String code;
  final String message;

  const AuthException({required this.code, required this.message});

  @override
  String toString() => 'AuthException($code): $message';
}

class NetworkException implements Exception {
  final String message;

  const NetworkException(this.message);

  @override
  String toString() => 'NetworkException: $message';
}

class SendOtpResult {
  final int expiresInSeconds;
  final int resendCooldownSeconds;

  const SendOtpResult({
    required this.expiresInSeconds,
    required this.resendCooldownSeconds,
  });
}

class AuthResult {
  final String userId;
  final String username;
  final int coins;
  final bool isNewUser;

  /// Whether the account has a verified phone number (false right after a
  /// username-only signup).
  final bool hasPhone;

  /// What the server gave this call as a gift (the welcome coins, plus the
  /// referral bonus on a fresh signup). Differs from [coins], the whole
  /// balance, when a username-only account adds its first phone number.
  final int giftCoins;

  /// "referral_not_found" if a referral code was supplied at signup but
  /// didn't resolve — signup still succeeded, this is informational only.
  final String? referralWarning;

  const AuthResult({
    required this.userId,
    required this.username,
    required this.coins,
    required this.isNewUser,
    this.hasPhone = true,
    int? giftCoins,
    this.referralWarning,
  }) : giftCoins = giftCoins ?? coins;
}

class AuthRepository {
  final Dio _dio;
  final SharedPreferences _prefs;

  AuthRepository({required Dio dio, required SharedPreferences prefs})
    : _dio = dio,
      _prefs = prefs;

  bool get hasAccessToken => _prefs.getString('jwt_access_token') != null;
  bool get hasRefreshToken => _prefs.getString('jwt_refresh_token') != null;
  String? get storedUserId => _prefs.getString('user_id');
  String? get storedUsername => _prefs.getString('username');
  int get storedCoins => _prefs.getInt('coins') ?? 0;

  /// False only for an account made with a username alone. A session stored
  /// before username accounts existed has no flag, and every one of those
  /// accounts has a phone.
  bool get storedHasPhone => _prefs.getBool('has_phone') ?? true;

  /// Whether the stored session belongs to this Eitaa player and will outlive
  /// today, so the game can open without asking the server.
  bool hasSessionOfEitaaUser(int eitaaId) {
    final refresh = _prefs.getString('jwt_refresh_token');
    return refresh != null &&
        _prefs.getInt('eitaa_user_id') == eitaaId &&
        (jwtSecondsLeft(refresh) ?? 0) > const Duration(days: 1).inSeconds;
  }

  Future<SendOtpResult> sendOtp({required String phone}) async {
    try {
      final response = await _dio.post(
        ApiEndpoints.sendOtp,
        data: {'phone': phone},
        options: Options(headers: {'Authorization': null}),
      );
      final data = response.data['data'] as Map<String, dynamic>;
      return SendOtpResult(
        expiresInSeconds: data['expires_in_seconds'] as int,
        resendCooldownSeconds: data['resend_cooldown_seconds'] as int,
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<AuthResult> verifyOtp({
    required String phone,
    required String code,
    String? referralCode,
  }) async {
    // A signed-in username-only account has the number attached to it, which
    // the server does by reading this request's token. An expired access token
    // would read as "nobody" and silently open a second account, so renew it
    // first.
    if (!storedHasPhone && hasRefreshToken) {
      try {
        await refreshToken();
      } catch (_) {
        // The verify call below reports whatever is really wrong.
      }
    }
    try {
      final response = await _dio.post(
        ApiEndpoints.verifyOtp,
        data: {
          'phone': phone,
          'code': code,
          if (referralCode != null && referralCode.isNotEmpty)
            'referral_code': referralCode,
        },
        options: Options(headers: {'Authorization': null}),
      );
      final data = response.data['data'] as Map<String, dynamic>;
      await _saveSession(data);
      return AuthResult(
        userId: data['user_id'] as String,
        username: data['username'] as String,
        coins: data['coins'] as int? ?? 0,
        isNewUser: data['is_new_user'] as bool? ?? false,
        hasPhone: data['has_phone'] as bool? ?? true,
        giftCoins: data['gift_coins'] as int?,
        referralWarning: data['referral_warning'] as String?,
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  /// Signs a new player up with a username alone (no phone, no code) and
  /// stores the session. Throws AuthException (`invalid_username`,
  /// `username_taken`, `too_many_accounts`) or NetworkException.
  Future<AuthResult> createUsernameAccount(String username) async {
    try {
      final response = await _dio.post(
        ApiEndpoints.usernameAccount,
        data: {'username': username},
      );
      final data = response.data['data'] as Map<String, dynamic>;
      await _saveSession(data);
      return AuthResult(
        userId: data['user_id'] as String,
        username: data['username'] as String,
        coins: data['coins'] as int? ?? 0,
        isNewUser: true,
        hasPhone: false,
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  /// Signs in with the signed data Eitaa opened the mini app with; the server
  /// makes the account the first time. Throws AuthException
  /// (`invalid_eitaa_data`, `eitaa_data_expired`, `eitaa_unavailable`,
  /// `account_banned`) or NetworkException.
  Future<AuthResult> signInWithEitaa(String initData) async {
    final eitaaId = eitaaUserId(initData);
    if (eitaaId == null) {
      throw AuthException(
        code: 'invalid_eitaa_data',
        message: errorMessageFor('invalid_eitaa_data'),
      );
    }
    try {
      final response = await _dio.post(
        ApiEndpoints.eitaaSignIn,
        data: {'init_data': initData},
      );
      final data = response.data['data'] as Map<String, dynamic>;
      await _saveSession(data);
      await _prefs.setInt('eitaa_user_id', eitaaId);
      return AuthResult(
        userId: data['user_id'] as String,
        username: data['username'] as String,
        coins: data['coins'] as int? ?? 0,
        isNewUser: data['is_new_user'] as bool? ?? false,
        hasPhone: data['has_phone'] as bool? ?? false,
        giftCoins: data['gift_coins'] as int?,
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  /// Entry point (b): an already-authenticated user submitting a referral
  /// code after the fact. One-time per account — the server rejects reuse.
  Future<int> redeemReferral(String code) async {
    try {
      final response = await _dio.post(
        ApiEndpoints.referralRedeem,
        data: {'referral_code': code},
      );
      final data = response.data['data'] as Map<String, dynamic>;
      final awarded = data['coins_awarded'] as int;
      await _prefs.setInt('coins', storedCoins + awarded);
      return awarded;
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  /// Renames the account. Throws AuthException with code `invalid_username`
  /// or `username_taken` on rejection.
  Future<String> updateUsername(String username) async {
    try {
      final response = await _dio.patch(
        ApiEndpoints.profileUsername,
        data: {'username': username},
      );
      final saved = response.data['data']['username'] as String;
      await _prefs.setString('username', saved);
      return saved;
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> setCoins(int coins) => _prefs.setInt('coins', coins);

  Future<void> creditCoins(int amount) =>
      _prefs.setInt('coins', storedCoins + amount);

  /// The caller's own referral code, for sharing with friends.
  Future<String> fetchMyReferralCode() async {
    try {
      final response = await _dio.get(ApiEndpoints.referralMe);
      final data = response.data['data'] as Map<String, dynamic>;
      return data['referral_code'] as String? ?? '';
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> refreshToken() async {
    final token = _prefs.getString('jwt_refresh_token');
    if (token == null) {
      throw AuthException(
        code: 'no_refresh_token',
        message: errorMessageFor('no_refresh_token'),
      );
    }
    try {
      final response = await _dio.post(
        ApiEndpoints.refresh,
        data: {'refresh_token': token},
        options: Options(headers: {'Authorization': null}),
      );
      final data = response.data['data'] as Map<String, dynamic>;
      await _prefs.setString(
        'jwt_access_token',
        data['access_token'] as String,
      );
      final hasPhone = data['has_phone'] as bool?;
      if (hasPhone != null) await _prefs.setBool('has_phone', hasPhone);
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> logout() async {
    await Future.wait([
      _prefs.remove('jwt_access_token'),
      _prefs.remove('jwt_refresh_token'),
      _prefs.remove('user_id'),
      _prefs.remove('username'),
      _prefs.remove('coins'),
      _prefs.remove('has_phone'),
      _prefs.remove('eitaa_user_id'),
    ]);
  }

  Future<void> _saveSession(Map<String, dynamic> data) async {
    await Future.wait([
      _prefs.setString('jwt_access_token', data['access_token'] as String),
      _prefs.setString('jwt_refresh_token', data['refresh_token'] as String),
      _prefs.setString('user_id', data['user_id'] as String),
      _prefs.setString('username', data['username'] as String),
      _prefs.setInt('coins', data['coins'] as int? ?? 0),
      _prefs.setBool('has_phone', data['has_phone'] as bool? ?? true),
    ]);
  }

  Exception _mapError(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.connectionError) {
      return const NetworkException(networkErrorMessage);
    }
    final code = apiErrorCode(e);
    return AuthException(code: code, message: errorMessageFor(code));
  }
}
