import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/utils/platform_features.dart';
import 'package:wordchain/features/app_update/data/app_version_models.dart';
import 'package:wordchain/features/app_update/data/app_version_repository.dart';
import 'package:wordchain/features/app_update/data/web_deployed_build.dart';
import 'package:wordchain/features/app_update/view/widgets/update_dialogs.dart';

import '../../helpers/z_test_app.dart';

class _Adapter implements HttpClientAdapter {
  final String body;
  final int status;
  Uri? asked;
  _Adapter(this.body, {this.status = 200});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    asked = options.uri;
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _dio(_Adapter adapter) =>
    Dio(BaseOptions(baseUrl: 'https://x.test'))..httpClientAdapter = adapter;

const _latest = ReleaseNotes(buildNumber: 12, versionName: '1.0.7');
const _own = ReleaseNotes(buildNumber: 11, versionName: '1.0.6');

void main() {
  group('a newer release on the web', () {
    final answer = jsonEncode({
      'data':
          const VersionCheck(
            updateAvailable: true,
            mandatory: true,
            latest: _latest,
            current: _own,
          ).toJson(),
    });

    Future<VersionCheck> check(Future<int?> Function()? deployed) =>
        AppVersionRepository(
          dio: _dio(_Adapter(answer)),
          deployedBuild: deployed,
        ).check(11);

    test('blocks once the site serves a newer build', () async {
      final c = await check(() async => 12);
      expect(c.mandatory, isTrue);
      expect(c.latest, _latest);
    });

    test('does not lock the player out while the site is behind', () async {
      for (final deployed in [11, 10, null]) {
        final c = await check(() async => deployed);
        expect(c.updateAvailable, isFalse, reason: '$deployed');
        expect(c.mandatory, isFalse, reason: '$deployed');
        expect(c.current, _own); // its own notes are still shown once
      }
    });

    test('the phone app never asks the site', () async {
      expect((await check(null)).mandatory, isTrue);
    });
  });

  group('WebDeployedBuild', () {
    Future<int?> read(_Adapter adapter) =>
        WebDeployedBuild(
          dio: _dio(adapter),
          page: () => Uri.parse('https://x.test/app/#/home?a=1'),
          now: () => DateTime.fromMillisecondsSinceEpoch(42),
        ).read();

    test('reads version.json beside the page, past any cache', () async {
      final adapter = _Adapter('{"version":"1.0.7","build_number":"12"}');
      expect(await read(adapter), 12);
      expect('${adapter.asked}', 'https://x.test/app/version.json?t=42');
    });

    test('null for a missing or broken file', () async {
      expect(await read(_Adapter('no', status: 404)), isNull);
      expect(await read(_Adapter('<html>')), isNull);
      expect(await read(_Adapter('{}')), isNull);
    });
  });

  testWidgets('the web dialog does not talk about installing', (tester) async {
    PlatformFeatures.debugIsWeb = true;
    addTearDown(() => PlatformFeatures.debugIsWeb = null);
    await tester.pumpWidget(
      zTestApp(
        Builder(
          builder:
              (c) => TextButton(
                onPressed:
                    () => showMandatoryUpdateDialog(
                      c,
                      latest: _latest,
                      onUpdate: () {},
                    ),
                child: const Text('go'),
              ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('باید آپدیت کنی!'), findsOneWidget);
    expect(find.textContaining('نصب کن'), findsNothing);
  });
}
