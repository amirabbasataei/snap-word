import 'dart:convert';
import 'dart:ui';

import 'eitaa_web_app_stub.dart'
    if (dart.library.js_interop) 'eitaa_web_app_web.dart'
    as platform;

/// The parts of the Eitaa messenger's SDK (`window.Eitaa.WebApp`) the game uses
/// while it runs as a mini app there. Only the Eitaa build has one
/// (`PlatformFeatures.eitaa`, docs/eitaa.md). Opened outside Eitaa, or when the
/// SDK did not load, [initData] is empty and the calls do nothing.
abstract class EitaaWebApp {
  factory EitaaWebApp() => platform.createEitaaWebApp();

  /// The signed data that says who the player is. Only the server may trust it.
  String get initData;

  /// Takes the game to its full height, keeps a downward drag from closing it
  /// and tells Eitaa that it is on screen. [onBack] is the messenger's back
  /// button, which a phone's own back button also presses while it is shown.
  void start({required VoidCallback onBack});

  void setBackButton({required bool visible});

  /// Opens [url] in the browser, outside Eitaa.
  void openLink(Uri url);

  /// Opens Eitaa's own «send to…» list with [text] and, after it, [link].
  void share(String text, {Uri? link});
}

/// The address of Eitaa's share page. A text without a link goes in `url`, which
/// Eitaa then uses as the whole message.
Uri eitaaShareUrl(String text, {Uri? link}) {
  final query =
      link == null
          ? 'url=${Uri.encodeComponent(text)}'
          : 'url=${Uri.encodeComponent('$link')}&text=${Uri.encodeComponent(text)}';
  return Uri.parse('https://eitaa.com/share/url?$query');
}

/// Whose [initData] it is, or null. Unverified: good for noticing that another
/// player opened the game on this device, never for deciding who somebody is.
int? eitaaUserId(String initData) {
  try {
    final user = Uri.splitQueryString(initData)['user'];
    if (user == null) return null;
    final id = (jsonDecode(user) as Map<String, dynamic>)['id'];
    return id is num ? id.toInt() : null;
  } catch (_) {
    return null;
  }
}
