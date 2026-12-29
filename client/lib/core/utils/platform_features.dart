import 'package:flutter/foundation.dart';

/// What this build of the app can do on the platform it runs on. Screens ask
/// here instead of checking `kIsWeb`, so a feature that arrives on the web later
/// is switched on in one place.
abstract final class PlatformFeatures {
  /// Tests set this to draw a screen as the web build does.
  @visibleForTesting
  static bool? debugIsWeb;

  static bool get _isWeb => debugIsWeb ?? kIsWeb;

  /// Coins and the subscription can be bought. Only Cafe Bazaar sells them so
  /// far, and it has no web payment.
  static bool get storePurchases => !_isWeb;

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
