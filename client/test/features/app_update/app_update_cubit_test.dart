import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wordchain/features/app_update/cubit/app_update_cubit.dart';
import 'package:wordchain/features/app_update/data/app_store_launcher.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/app_update/data/app_version_repository.dart';

class _Repo extends Fake implements AppVersionRepository {
  VersionCheck? answer;
  Object? error;
  int calls = 0;

  @override
  Future<VersionCheck> check(int build) async {
    calls++;
    if (error != null) throw error!;
    return answer!;
  }
}

const _v10 = ReleaseNotes(
  buildNumber: 10,
  versionName: '1.0.5',
  changelog: 'یکی\n\nدو',
);
const _v8 = ReleaseNotes(
  buildNumber: 8,
  versionName: '1.0.3',
  changelog: 'تازه‌ها',
);

Future<AppUpdateCubit> _cubit(
  _Repo repo, {
  Map<String, Object> prefs = const {},
  DateTime Function()? now,
  int build = 8,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final cubit = AppUpdateCubit(
    repo: repo,
    prefs: await SharedPreferences.getInstance(),
    now: now,
  );
  cubit.start(build);
  await pumpEventQueue();
  return cubit;
}

void main() {
  test('an optional update raises updateAvailable, not mandatory', () async {
    final repo =
        _Repo()
          ..answer = const VersionCheck(updateAvailable: true, latest: _v10);
    final cubit = await _cubit(repo);
    expect(cubit.state.updateAvailable, isTrue);
    expect(cubit.state.mandatory, isFalse);
    expect(cubit.state.latest!.versionName, '1.0.5');
    expect(cubit.state.latest!.changes, ['یکی', 'دو']);
  });

  test('a mandatory update is reported, and kept offline', () async {
    final repo =
        _Repo()
          ..answer = const VersionCheck(
            updateAvailable: true,
            mandatory: true,
            latest: _v10,
          );
    final first = await _cubit(repo);
    expect(first.state.mandatory, isTrue);

    // Next launch with no network: the cached answer still blocks this build.
    final prefs = await SharedPreferences.getInstance();
    final offline = _Repo()..error = Exception('offline');
    final second = AppUpdateCubit(repo: offline, prefs: prefs)..start(8);
    expect(second.state.mandatory, isTrue);
    await pumpEventQueue();
    expect(second.state.mandatory, isTrue);
  });

  test('a cached answer given to another build is ignored', () async {
    final repo =
        _Repo()
          ..answer = const VersionCheck(
            updateAvailable: true,
            mandatory: true,
            latest: _v10,
          );
    await _cubit(repo);
    final prefs = await SharedPreferences.getInstance();
    final offline = _Repo()..error = Exception('offline');
    // Updated to build 10: the old «must update» verdict does not apply.
    final cubit = AppUpdateCubit(repo: offline, prefs: prefs)..start(10);
    expect(cubit.state.mandatory, isFalse);
    expect(cubit.state.updateAvailable, isFalse);
  });

  test('a failed check keeps what was known and never throws', () async {
    final repo =
        _Repo()
          ..answer = const VersionCheck(updateAvailable: true, latest: _v10);
    final cubit = await _cubit(repo);
    repo.error = Exception('boom');
    await cubit.check(force: true);
    expect(cubit.state.updateAvailable, isTrue);
  });

  test('resume checks are throttled; force bypasses', () async {
    var t = DateTime(2026, 11, 15, 12);
    final repo = _Repo()..answer = VersionCheck.upToDate;
    final cubit = await _cubit(repo, now: () => t);
    expect(repo.calls, 1);
    await cubit.check();
    expect(repo.calls, 1);
    t = t.add(AppUpdateCubit.minCheckGap + const Duration(seconds: 1));
    await cubit.check();
    expect(repo.calls, 2);
    await cubit.check(force: true);
    expect(repo.calls, 3);
  });

  group('what is new', () {
    test('a fresh install is not told what changed', () async {
      final repo = _Repo()..answer = const VersionCheck(current: _v8);
      final cubit = await _cubit(repo);
      expect(cubit.state.whatsNew, isNull);
    });

    test('after an update the notes show once, then are marked seen', () async {
      final repo = _Repo()..answer = const VersionCheck(current: _v8);
      final cubit = await _cubit(repo, prefs: {AppUpdateCubit.seenBuildKey: 7});
      expect(cubit.state.whatsNew, _v8);
      await cubit.markWhatsNewSeen();
      expect(cubit.state.whatsNew, isNull);

      // And not again on the next launch.
      final prefs = await SharedPreferences.getInstance();
      final again = AppUpdateCubit(repo: repo, prefs: prefs)..start(8);
      await pumpEventQueue();
      expect(again.state.whatsNew, isNull);
    });

    test(
      'no notes written for this build: nothing to show, marked seen',
      () async {
        final repo = _Repo()..answer = VersionCheck.upToDate;
        final cubit = await _cubit(
          repo,
          prefs: {AppUpdateCubit.seenBuildKey: 7},
        );
        expect(cubit.state.whatsNew, isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt(AppUpdateCubit.seenBuildKey), 8);
      },
    );

    test('a build that must update is not shown notes on top', () async {
      final repo =
          _Repo()
            ..answer = const VersionCheck(
              updateAvailable: true,
              mandatory: true,
              latest: _v10,
              current: _v8,
            );
      final cubit = await _cubit(repo, prefs: {AppUpdateCubit.seenBuildKey: 7});
      expect(cubit.state.mandatory, isTrue);
      expect(cubit.state.whatsNew, isNull);
    });
  });

  test('an unknown build number (0) never asks the server', () async {
    final repo = _Repo()..answer = VersionCheck.upToDate;
    SharedPreferences.setMockInitialValues({});
    AppUpdateCubit(
      repo: repo,
      prefs: await SharedPreferences.getInstance(),
    ).start(0);
    await pumpEventQueue();
    expect(repo.calls, 0);
  });

  test('VersionCheck parses the server body and ignores a lone flag', () {
    final c = VersionCheck.fromJson({
      'update_available': true,
      'mandatory': true,
      'latest': {
        'build_number': 10,
        'version_name': '1.0.5',
        'changelog': 'x',
        'store_url': 'https://example.com',
      },
      'current': null,
    });
    expect(c.latest!.storeUrl, 'https://example.com');
    expect(c.current, isNull);
    expect(
      VersionCheck.fromJson({
        'update_available': true,
        'latest': null,
      }).updateAvailable,
      isFalse,
    );
    expect(VersionCheck.fromJson(c.toJson()), c);
  });

  group('AppStoreLauncher', () {
    test('tries the Bazaar app, then its web page', () async {
      final tried = <Uri>[];
      Future<bool> opener(Uri u) async {
        tried.add(u);
        return u.scheme == 'https';
      }

      expect(await AppStoreLauncher(opener: opener).open(), isTrue);
      expect(tried, [AppStoreLauncher.bazaarApp, AppStoreLauncher.bazaarWeb]);
    });

    test('a release link wins and nothing else is tried', () async {
      final tried = <Uri>[];
      final launcher = AppStoreLauncher(
        opener: (u) async {
          tried.add(u);
          return true;
        },
      );
      expect(await launcher.open(storeUrl: 'https://example.com/app'), isTrue);
      expect(tried.single.toString(), 'https://example.com/app');
    });

    test('on the web the page is reloaded, no store is opened', () async {
      var reloads = 0;
      final tried = <Uri>[];
      final launcher = AppStoreLauncher(
        opener: (u) async {
          tried.add(u);
          return true;
        },
        reload: () => reloads++,
      );
      expect(await launcher.open(storeUrl: 'https://example.com'), isTrue);
      expect(reloads, 1);
      expect(tried, isEmpty);
    });

    test('reports false, never throws, when nothing opens', () async {
      final launcher = AppStoreLauncher(opener: (_) async => throw 'no app');
      expect(await launcher.open(), isFalse);
    });
  });
}
