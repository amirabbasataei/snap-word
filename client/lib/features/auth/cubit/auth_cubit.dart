import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logger/logger.dart';
import 'package:wordchain/core/services/eitaa/eitaa_web_app.dart';
import 'package:wordchain/core/services/notification_service.dart';
import 'package:wordchain/core/services/sync_service.dart';
import 'package:wordchain/features/auth/data/auth_repository.dart';
import 'package:wordchain/core/services/analytics_service.dart';

part 'auth_state.dart';

class AuthCubit extends Cubit<AuthState> {
  final AuthRepository _repo;
  final SyncService _syncService;
  final NotificationService? _notifications;

  /// Set in the Eitaa build only: who the player is comes from there.
  final EitaaWebApp? _eitaa;
  final _log = Logger();

  AuthCubit({
    required AuthRepository authRepository,
    required SyncService syncService,
    NotificationService? notificationService,
    EitaaWebApp? eitaa,
  }) : _repo = authRepository,
       _syncService = syncService,
       _notifications = notificationService,
       _eitaa = eitaa,
       super(const AuthInitial());

  bool get isGuest => state is! AuthAuthenticated;

  /// Called once at startup. Resolves to AuthAuthenticated or AuthGuest.
  Future<void> init() async {
    emit(const AuthLoading());
    if (await _startWithEitaa()) return;

    if (_repo.hasAccessToken) {
      final userId = _repo.storedUserId;
      final username = _repo.storedUsername;
      if (userId != null && username != null) {
        emit(
          AuthAuthenticated(
            userId: userId,
            username: username,
            coins: _repo.storedCoins,
            hasPhone: _repo.storedHasPhone,
          ),
        );
        unawaited(_syncService.sync());
        return;
      }
    }

    if (_repo.hasRefreshToken) {
      try {
        await _repo.refreshToken();
        final userId = _repo.storedUserId ?? '';
        final username = _repo.storedUsername ?? '';
        emit(
          AuthAuthenticated(
            userId: userId,
            username: username,
            coins: _repo.storedCoins,
            hasPhone: _repo.storedHasPhone,
          ),
        );
        unawaited(_syncService.sync());
        return;
      } catch (e) {
        _log.w('Token refresh failed at startup: $e');
        await _repo.logout();
      }
    }

    emit(const AuthGuest());
  }

  /// The longest the first screen waits for the server's answer to a sign-in.
  static const _eitaaStartTimeout = Duration(seconds: 8);

  /// Signs in whoever opened the mini app, unless the stored session already is
  /// theirs. False leaves the decision to the stored session. When the sign-in
  /// fails the game opens for a guest, and the first online door tries again
  /// (`ensureAccount`).
  Future<bool> _startWithEitaa() async {
    final eitaaId = eitaaUserId(_eitaa?.initData ?? '');
    if (eitaaId == null || _repo.hasSessionOfEitaaUser(eitaaId)) return false;
    // Another player's session, or one about to end: never theirs to play on.
    await _repo.logout();
    try {
      await signInWithEitaa().timeout(_eitaaStartTimeout);
    } catch (e) {
      _log.w('Eitaa sign-in failed at startup: $e');
      if (state is! AuthAuthenticated) emit(const AuthGuest());
    }
    return true;
  }

  /// Signs in with the data Eitaa opened the mini app with. Throws
  /// AuthException / NetworkException.
  Future<AuthResult> signInWithEitaa() async {
    final result = await _repo.signInWithEitaa(_eitaa?.initData ?? '');
    emit(
      AuthAuthenticated(
        userId: result.userId,
        username: result.username,
        coins: result.coins,
        hasPhone: result.hasPhone,
      ),
    );
    unawaited(_syncService.sync());
    trackEvent(result.isNewUser ? AnalyticsEvent.signup : AnalyticsEvent.login);
    trackEvent(AnalyticsEvent.identify);
    flushAnalytics();
    return result;
  }

  /// Sends (or resends) a 4-digit OTP to [phone]. Throws AuthException /
  /// NetworkException on failure — the caller (OtpFlowCubit) owns the
  /// countdown/error UI, so this does not touch AuthCubit's own state.
  Future<SendOtpResult> sendOtp({required String phone}) {
    return _repo.sendOtp(phone: phone);
  }

  /// Verifies the OTP and, on success, transitions to AuthAuthenticated.
  /// Throws AuthException / NetworkException on failure so the OTP screen
  /// can show inline/per-box errors instead of a page-level banner.
  Future<AuthResult> verifyOtp({
    required String phone,
    required String code,
    String? referralCode,
  }) async {
    final result = await _repo.verifyOtp(
      phone: phone,
      code: code,
      referralCode: referralCode,
    );
    emit(
      AuthAuthenticated(
        userId: result.userId,
        username: result.username,
        coins: result.coins,
        hasPhone: result.hasPhone,
      ),
    );
    unawaited(_syncService.sync());
    // `identify` goes out with the fresh token, so the server links this
    // install (and the guest history before signup) to the account.
    trackEvent(result.isNewUser ? AnalyticsEvent.signup : AnalyticsEvent.login);
    trackEvent(AnalyticsEvent.identify);
    flushAnalytics();
    return result;
  }

  /// Signs a new player up with a username alone and signs them in. Throws
  /// AuthException / NetworkException so the dialog can show the reason.
  Future<AuthResult> createUsernameAccount(String username) async {
    final result = await _repo.createUsernameAccount(username);
    emit(
      AuthAuthenticated(
        userId: result.userId,
        username: result.username,
        coins: result.coins,
        hasPhone: false,
      ),
    );
    unawaited(_syncService.sync());
    trackEvent(AnalyticsEvent.signup);
    trackEvent(AnalyticsEvent.identify);
    flushAnalytics();
    return result;
  }

  /// Overwrites the balance with the authoritative server value.
  Future<void> setCoins(int coins) async {
    await _repo.setCoins(coins);
    final current = state;
    if (current is AuthAuthenticated && current.coins != coins) {
      emit(current.copyWith(coins: coins));
    }
  }

  /// Adds server-credited coins (e.g. a claimed reward) to the live balance.
  Future<void> creditCoins(int amount) async {
    await _repo.creditCoins(amount);
    final current = state;
    if (current is AuthAuthenticated) {
      emit(current.copyWith(coins: current.coins + amount));
    }
  }

  Future<void> updateUsername(String username) async {
    final saved = await _repo.updateUsername(username);
    final current = state;
    if (current is AuthAuthenticated) emit(current.copyWith(username: saved));
  }

  Future<String> fetchMyReferralCode() => _repo.fetchMyReferralCode();

  /// Entry point (b): post-login, one-time referral redemption. Throws on
  /// failure (self-referral, not found, or already used).
  Future<int> redeemReferral(String code) async {
    final awarded = await _repo.redeemReferral(code);
    final current = state;
    if (current is AuthAuthenticated) {
      emit(current.copyWith(coins: current.coins + awarded));
    }
    return awarded;
  }

  void continueAsGuest() => emit(const AuthGuest());

  Future<void> logout() async {
    // Must run while the access token is still valid.
    await _notifications?.deregisterToken();
    await _repo.logout();
    emit(const AuthGuest());
  }
}
