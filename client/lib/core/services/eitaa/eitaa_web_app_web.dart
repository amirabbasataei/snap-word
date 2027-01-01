import 'dart:js_interop';
import 'dart:ui';

import 'package:logger/logger.dart';

import 'eitaa_web_app.dart';

@JS('Eitaa')
external _Eitaa? get _eitaa;

extension type _Eitaa(JSObject _) implements JSObject {
  @JS('WebApp')
  external _WebApp? get webApp;
}

extension type _WebApp(JSObject _) implements JSObject {
  external String? get initData;
  external void ready();
  external void expand();
  external void disableVerticalSwipes();
  external void openLink(String url);
  external void openEitaaLink(String url);
  @JS('BackButton')
  external _BackButton get backButton;
}

extension type _BackButton(JSObject _) implements JSObject {
  external void show();
  external void hide();
  external void onClick(JSFunction callback);
}

EitaaWebApp createEitaaWebApp() => _EitaaWebApp();

class _EitaaWebApp implements EitaaWebApp {
  final Logger _log = Logger();

  /// The SDK throws on what the player's Eitaa version does not support; no such
  /// call may take the game down.
  void _call(String what, void Function(_WebApp app) body) {
    final app = _eitaa?.webApp;
    if (app == null) return;
    try {
      body(app);
    } catch (e) {
      _log.w('Eitaa $what failed: $e');
    }
  }

  @override
  String get initData => _eitaa?.webApp?.initData ?? '';

  @override
  void start({required VoidCallback onBack}) {
    _call('back button', (a) => a.backButton.onClick(onBack.toJS));
    _call('expand', (a) => a.expand());
    _call('swipes', (a) => a.disableVerticalSwipes());
    _call('ready', (a) => a.ready());
  }

  @override
  void setBackButton({required bool visible}) => _call(
    'back button',
    (a) => visible ? a.backButton.show() : a.backButton.hide(),
  );

  @override
  void openLink(Uri url) => _call('link', (a) => a.openLink('$url'));

  @override
  void share(String text, {Uri? link}) => _call(
    'share',
    (a) => a.openEitaaLink('${eitaaShareUrl(text, link: link)}'),
  );
}
