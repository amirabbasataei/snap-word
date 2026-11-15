import 'dart:async';
import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/app_update/data/app_version_repository.dart';

class AppUpdateState extends Equatable {
  /// What the server last said about this build (or the cached copy of it).
  final VersionCheck check;

  /// The release notes of this very build were not shown yet (the player has
  /// just updated).
  final bool whatsNewPending;

  const AppUpdateState({
    this.check = VersionCheck.upToDate,
    this.whatsNewPending = false,
  });

  /// A newer version exists: the profile tab shows its badge and button.
  bool get updateAvailable => check.updateAvailable;

  /// This build must not be played until it is updated.
  bool get mandatory => check.updateAvailable && check.mandatory;

  ReleaseNotes? get latest => check.latest;

  /// The notes to show once after an update. Never for a build that is itself
  /// out of date and forced to update: it would pile a dialog on a dialog.
  ReleaseNotes? get whatsNew =>
      whatsNewPending && !mandatory ? check.current : null;

  @override
  List<Object?> get props => [check, whatsNewPending];
}

/// App-wide singleton: knows whether a newer build exists (badge on the
/// profile tab, «آپدیت» card, the mandatory-update dialog) and whether the
/// player should now be told what the update they just installed changed.
class AppUpdateCubit extends Cubit<AppUpdateState> {
  static const seenBuildKey = 'app_update_seen_build';
  static const cacheKey = 'app_update_check_v1';

  /// Resumes re-check at most this often (a manual [check] can force it).
  static const minCheckGap = Duration(minutes: 10);

  static final _log = Logger();

  final AppVersionRepository _repo;
  final SharedPreferences _prefs;

  /// This install's build number (the `+N` of the pubspec version); known
  /// once [start] has read it from the platform.
  int buildNumber = 0;
  final DateTime Function() _now;

  DateTime? _lastCheck;
  bool _checking = false;

  AppUpdateCubit({
    required AppVersionRepository repo,
    required SharedPreferences prefs,
    DateTime Function()? now,
  }) : _repo = repo,
       _prefs = prefs,
       _now = now ?? DateTime.now,
       super(const AppUpdateState());

  /// Reads what is stored, then asks the server in the background. Offline,
  /// the cached answer still blocks a build that was known to be mandatory.
  void start(int build) {
    if (build < 1) return;
    buildNumber = build;
    // A fresh install has nothing to be told «what changed»: remember this
    // build as seen, so only a later update shows notes.
    if (_prefs.getInt(seenBuildKey) == null) {
      unawaited(_prefs.setInt(seenBuildKey, buildNumber));
    }
    final cached = _readCache();
    if (cached != null) emit(_stateFor(cached));
    unawaited(check(force: true));
  }

  AppUpdateState _stateFor(VersionCheck check) => AppUpdateState(
    check: check,
    whatsNewPending: (_prefs.getInt(seenBuildKey) ?? buildNumber) < buildNumber,
  );

  /// Asks the server; failures keep what is known. Never throws.
  Future<void> check({bool force = false}) async {
    if (_checking || buildNumber < 1) return;
    final last = _lastCheck;
    if (!force && last != null && _now().difference(last) < minCheckGap) return;
    _checking = true;
    try {
      final result = await _repo.check(buildNumber);
      _lastCheck = _now();
      unawaited(
        _prefs.setString(
          cacheKey,
          jsonEncode({'build': buildNumber, 'check': result.toJson()}),
        ),
      );
      // Nothing was written about this build: nothing to show, don't wait.
      if (result.current == null && _stateFor(result).whatsNewPending) {
        await _prefs.setInt(seenBuildKey, buildNumber);
      }
      if (!isClosed) emit(_stateFor(result));
    } catch (e) {
      _log.d('version check skipped: $e');
    } finally {
      _checking = false;
    }
  }

  /// The player has read the notes of this build.
  Future<void> markWhatsNewSeen() async {
    await _prefs.setInt(seenBuildKey, buildNumber);
    if (!isClosed) emit(_stateFor(state.check));
  }

  /// The last answer, only if it was given to this very build: after an
  /// update the old «you must update» answer is stale.
  VersionCheck? _readCache() {
    try {
      final raw = _prefs.getString(cacheKey);
      if (raw == null) return null;
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['build'] != buildNumber) return null;
      return VersionCheck.fromJson(json['check'] as Map<String, dynamic>);
    } catch (e) {
      _log.w('version cache ignored: $e');
      return null;
    }
  }
}
