import 'package:go_router/go_router.dart';

/// Path of the screen the player is actually looking at.
///
/// `routerDelegate.currentConfiguration.uri` ignores routes opened with
/// `GoRouter.push` (go_router documents this), and every `/game` entry is a
/// push, so the uri still reads `/home`. The last match is the visible one.
String currentRoutePath(GoRouter router) {
  final matches = router.routerDelegate.currentConfiguration;
  if (matches.isEmpty) return matches.uri.path;
  return Uri.parse(matches.last.matchedLocation).path;
}

bool isInGameRoute(GoRouter router) => currentRoutePath(router) == '/game';
