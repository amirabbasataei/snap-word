import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/services/eitaa/eitaa_web_app.dart';

/// Keeps Eitaa's back button in step with the game: hidden on Home, where back
/// closes the mini app, shown on every other page and over an open dialog. A
/// press does what Android's back button does in the phone app; on a tab, which
/// has nothing under it, it goes Home.
///
/// It must also be one of the router's observers: dialogs are not routes of the
/// router, so its own notifications miss them.
class EitaaBackButton extends NavigatorObserver {
  final EitaaWebApp _eitaa;
  GoRouter? _router;
  bool _scheduled = false;
  bool? _visible;

  EitaaBackButton(this._eitaa);

  void attach(GoRouter router) {
    _router = router;
    router.routerDelegate.addListener(_changed);
    _eitaa.start(onBack: pressed);
    _changed();
  }

  /// Read after the frame: in the middle of a push the navigator still holds the
  /// old pages.
  void _changed() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final router = _router;
      if (router == null) return;
      final path = currentRoutePath(router);
      final visible =
          path != '/splash' &&
          (path != '/home' || (navigator?.canPop() ?? false));
      if (visible == _visible) return;
      _visible = visible;
      _eitaa.setBackButton(visible: visible);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @visibleForTesting
  Future<void> pressed() async {
    final router = _router;
    if (router == null) return;
    if (await router.routerDelegate.popRoute()) return;
    if (currentRoutePath(router) != '/home') router.go('/home');
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _changed();
}
