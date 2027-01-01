import 'package:flutter/foundation.dart';

/// What this build of the app can do on the platform it runs on. Screens ask
/// here instead of checking `kIsWeb`, so a feature that arrives on the web later
/// is switched on in one place.
abstract final class PlatformFeatures {
  /// Tests set this to draw a screen as the web build does.
  @visibleForTesting
  static bool? debugIsWeb;

  /// Tests set this (with [debugIsWeb]) to draw a screen as the Eitaa build does.
  @visibleForTesting
  static bool? debugEitaa;

  static bool get _isWeb => debugIsWeb ?? kIsWeb;

  /// The web build that runs inside the Eitaa messenger as a mini app
  /// (`scripts/build_eitaa.sh`). Eitaa's publishing rules, docs/eitaa.md, are the
  /// reason for the four differences below it.
  static bool get eitaa =>
      debugEitaa ?? const bool.fromEnvironment('EITAA_MINI_APP');

  /// The player signs in and out by themselves: a username, a phone number. In
  /// Eitaa they always are who Eitaa says they are.
  static bool get ownSignIn => !eitaa;

  /// Players can write messages to each other (preset taunts are not messages).
  static bool get typedMessages => !eitaa;

  /// The system's share sheet, which takes an image. Eitaa has its own, for text.
  static bool get shareSheet => !eitaa;

  /// The game may send players to an app store.
  static bool get storeLinks => !eitaa;

  /// Coins and the subscription can be bought. Only Cafe Bazaar sells them so
  /// far, and it has no web payment.
  static bool get storePurchases => !_isWeb;

  /// Rewarded videos. The ad network has no web version.
  static bool get rewardedAds => !_isWeb;

  /// Push notifications. Firebase is not configured for the web, and the server
  /// takes only `android` / `ios` tokens.
  static bool get pushNotifications => !_isWeb;

  /// A new version is installed from a store. The web app gets it by loading the
  /// page again.
  static bool get storeUpdates => !_isWeb;

  /// An image can be written to a temp file and shared at any time. A browser
  /// shares it from memory, and only right after a tap.
  static bool get tempFiles => !_isWeb;
}
