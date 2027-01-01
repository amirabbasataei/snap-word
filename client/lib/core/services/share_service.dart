import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:logger/logger.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wordchain/core/services/analytics_service.dart';
import 'package:wordchain/core/services/share_image_renderer.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/share/view/share_ready_dialog.dart';
import 'package:wordchain/features/share/view/share_story_card.dart';

class DailyChallengeResult {
  final int dayNumber;
  final int score;
  final int chainLength;
  final List<String> wordChain;

  const DailyChallengeResult({
    required this.dayNumber,
    required this.score,
    required this.chainLength,
    required this.wordChain,
  });
}

/// Sends [text], with [link] under it when there is one.
typedef ShareText = Future<void> Function(String text, {Uri? link});

typedef ShareFiles = Future<void> Function(XFile image, String text);

class ShareService {
  /// The player's own referral code, or null for a guest / when it cannot be
  /// fetched. Never throws; sharing must work without it.
  final Logger _log = Logger();
  final Future<String?> Function() _inviteCode;
  final ShareImageRenderer _renderer;
  final ShareFiles _shareFile;
  final ShareText _sendText;

  /// Our page in the messenger (`eitaa.com/<app>/<mini app>`), for the invite
  /// text of the Eitaa build. Empty until the mini app is registered.
  static const _eitaaAppUrl = String.fromEnvironment('EITAA_APP_URL');

  ShareService({
    Future<String?> Function()? inviteCode,
    ShareImageRenderer renderer = const ShareImageRenderer(),
    ShareFiles? shareFile,
    ShareText? sendText,
  }) : _inviteCode = inviteCode ?? (() async => null),
       _renderer = renderer,
       _shareFile = shareFile ?? _systemShareFile,
       _sendText = sendText ?? _systemShareText;

  static Future<void> _systemShareText(String text, {Uri? link}) async {
    await Share.share(link == null ? text : '$text\n$link');
  }

  static Future<void> _systemShareFile(XFile image, String text) async {
    await Share.shareXFiles([image], text: text);
  }

  Future<void> shareDaily(
    BuildContext context,
    DailyChallengeResult result,
  ) async {
    trackEvent(AnalyticsEvent.share, {'kind': 'daily'});
    final code = await _safeCode();
    if (!context.mounted) return;
    final sent = await _shareCard(
      context,
      name: 'zanjir_daily_${result.dayNumber}',
      card: ShareStoryCard(
        heading: 'چالش روزانهٔ ${toPersianDigits(result.dayNumber)}',
        score: result.score,
        chainLength: result.chainLength,
        words: result.wordChain,
        inviteCode: code,
      ),
      caption: _caption(
        'چالش روزانهٔ زنجیر رو ${formatPersianNumber(result.score)} امتیاز زدم!',
        code,
      ),
    );
    if (sent) return;
    final chain = result.wordChain.join(' → ');
    await Share.share(
      'زنجیر · چالش روزانهٔ ${toPersianDigits(result.dayNumber)}\n'
      'امتیاز: ${formatPersianNumber(result.score)} · طول زنجیر: '
      '${toPersianDigits(result.chainLength)} کلمه\n$chain',
    );
  }

  Future<void> shareMatch(
    BuildContext context, {
    required int score,
    required int chainLength,
    List<String> words = const [],
    bool? won,
  }) async {
    trackEvent(AnalyticsEvent.share, {'kind': 'match'});
    final code = await _safeCode();
    if (!context.mounted) return;
    final sent = await _shareCard(
      context,
      name: 'zanjir_match',
      card: ShareStoryCard(
        heading: won == true ? 'برنده شدم!' : 'نتیجهٔ من',
        score: score,
        chainLength: chainLength,
        words: words,
        mood: won == false ? ZMascotMood.sad : ZMascotMood.happy,
        inviteCode: code,
      ),
      caption: _caption(
        'زنجیر رو پاره کردم! امتیاز: ${formatPersianNumber(score)} · '
        'طول زنجیر: ${toPersianDigits(chainLength)} کلمه',
        code,
      ),
    );
    if (sent) return;
    await Share.share(
      'زنجیر رو پاره کردم! امتیاز: ${formatPersianNumber(score)} · '
      'طول زنجیر: ${toPersianDigits(chainLength)} کلمه',
    );
  }

  String _caption(String line, String? code) =>
      code == null ? line : '$line\nکد دعوت من در زنجیر: $code';

  Future<String?> _safeCode() async {
    try {
      final code = await _inviteCode().timeout(const Duration(seconds: 4));
      return (code == null || code.isEmpty) ? null : code;
    } catch (_) {
      return null;
    }
  }

  /// Renders [card] and opens the share sheet with it. False when that failed,
  /// so the caller falls back to plain text.
  Future<bool> _shareCard(
    BuildContext context, {
    required String name,
    required ShareStoryCard card,
    required String caption,
  }) async {
    if (!PlatformFeatures.shareSheet) {
      await _sendText(caption);
      return true;
    }
    try {
      final image = await _renderer.renderToFile(
        context,
        card,
        size: ShareStoryCard.size,
        name: name,
      );
      if (PlatformFeatures.tempFiles) {
        await _shareFile(image, caption);
      } else {
        if (!context.mounted) return true;
        await _shareInBrowser(context, image, caption);
      }
      return true;
    } catch (e, st) {
      _log.w('share image failed', error: e, stackTrace: st);
      return false;
    }
  }

  /// A browser opens its share sheet only within a few seconds of a tap. When
  /// fetching the code and drawing the image took longer, it refuses and the
  /// player is asked for a second tap. A browser that cannot share files at all
  /// then downloads the image.
  Future<void> _shareInBrowser(
    BuildContext context,
    XFile image,
    String caption,
  ) async {
    try {
      Share.downloadFallbackEnabled = false;
      await _shareFile(image, caption);
    } catch (e) {
      _log.d('share sheet refused, asking for a tap: $e');
      if (!context.mounted) return;
      await showShareReadyDialog(
        context,
        onShare: () {
          Share.downloadFallbackEnabled = true;
          unawaited(
            _shareFile(image, caption).catchError((Object e) {
              _log.w('share image failed', error: e);
            }),
          );
        },
      );
    }
  }

  /// The join code of a private group room.
  Future<void> shareRoomCode(String code) async {
    trackEvent(AnalyticsEvent.share, {'kind': 'room'});
    await _sendText(PartyCopy.shareRoom(code));
  }

  /// Invite text for social apps and SMS. The code is what the friend enters
  /// at signup (100 coins) or in Profile → Settings (50 coins).
  Future<void> shareInvite({required String code}) async {
    trackEvent(AnalyticsEvent.share, {'kind': 'invite'});
    if (!PlatformFeatures.storeLinks) {
      // No signup there to enter the code at, and no links to app stores.
      await _sendText(
        'بیا با هم زنجیر کلمه بازی کنیم! 🔗\n'
        'توی بازی برو به «من»، «کد دعوت داری؟» رو بزن و با این کد سکهٔ هدیه بگیر: $code',
        link: _eitaaAppUrl.isEmpty ? null : Uri.parse(_eitaaAppUrl),
      );
      return;
    }
    await _sendText('''بیا با هم زنجیر کلمه بازی کنیم! 🔗
موقع ثبت‌نام این کد دعوت رو وارد کن و سکهٔ هدیه بگیر: $code
دانلود و بازی: https://cafebazaar.ir/app/com.ataei.zanjir''');
  }
}
