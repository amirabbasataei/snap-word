import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/features/app_update/cubit/app_update_cubit.dart';
import 'package:wordchain/features/app_update/data/app_store_launcher.dart';
import 'package:wordchain/features/app_update/view/open_store_page.dart';
import 'package:wordchain/features/app_update/view/widgets/update_dialogs.dart';

/// Decides when the app-wide update dialogs appear, from outside any screen:
/// the mandatory-update dialog and the «what changed» dialog after an update.
///
/// Neither is shown on the splash (the first frames stay clean) nor over a
/// live game: a dialog is held back until the player is somewhere else, and
/// shows up the moment they leave the game. Also re-checks the server when
/// the app comes back to the foreground.
class AppUpdatePrompter with WidgetsBindingObserver {
  final AppUpdateCubit _cubit;
  final GoRouter _router;
  final AppStoreLauncher _launcher;

  /// The installed build number; null when the platform cannot say.
  final Future<int?> Function() _build;

  /// The navigator's overlay context (under the app's theme and RTL), or null
  /// before the first frame.
  final BuildContext? Function() _context;

  StreamSubscription<AppUpdateState>? _sub;
  bool _showing = false;
  bool _started = false;
  bool _scheduled = false;

  AppUpdatePrompter({
    required AppUpdateCubit cubit,
    required GoRouter router,
    required AppStoreLauncher launcher,
    required Future<int?> Function() build,
    required BuildContext? Function() context,
  }) : _cubit = cubit,
       _router = router,
       _launcher = launcher,
       _build = build,
       _context = context;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _sub = _cubit.stream.listen((_) => _schedule());
    _router.routerDelegate.addListener(_schedule);
    unawaited(_build().then((b) => _cubit.start(b ?? 0)));
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.routerDelegate.removeListener(_schedule);
    _sub?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_cubit.check());
  }

  bool get _canInterrupt {
    final path = currentRoutePath(_router);
    return path != '/splash' && !isGamePath(path);
  }

  /// A route change is announced while the navigator is still busy with it
  /// (a dialog pushed from there would assert), so look again after the frame.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        _maybeShow();
      })
      ..scheduleFrame();
  }

  void _maybeShow() {
    if (_showing || !_canInterrupt) return;
    final context = _context();
    if (context == null || !context.mounted) return;
    final state = _cubit.state;
    final latest = state.latest;
    if (state.mandatory && latest != null) {
      // Never resolves: only installing the update (a restart) ends it.
      _showing = true;
      unawaited(
        showMandatoryUpdateDialog(
          context,
          latest: latest,
          onUpdate:
              () => unawaited(
                openStorePage(context, _launcher, storeUrl: latest.storeUrl),
              ),
        ).whenComplete(() => _showing = false),
      );
      return;
    }
    final notes = state.whatsNew;
    if (notes != null && notes.changes.isNotEmpty) {
      _showing = true;
      unawaited(
        showWhatsNewDialog(context, release: notes)
            .then((_) => _cubit.markWhatsNewSeen())
            .whenComplete(() => _showing = false),
      );
    }
  }
}
