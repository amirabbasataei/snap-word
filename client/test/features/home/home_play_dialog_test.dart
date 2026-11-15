import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/home/view/widgets/home_play_dialog.dart';

import '../../helpers/z_test_app.dart';

Future<void> _open(
  WidgetTester tester,
  ValueChanged<HomePlayMode?> onResult, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    zTestApp(
      Builder(
        builder:
            (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed:
                      () async => onResult(await showHomePlayDialog(context)),
                  child: const Text('open'),
                ),
              ),
            ),
      ),
      brightness: brightness,
      reduceMotion: true,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

void main() {
  setUpAll(loadVazirmatn);

  testWidgets('shows both ways to play', (tester) async {
    await _open(tester, (_) {});
    expect(find.text(HomePlayDialog.title), findsOneWidget);
    expect(find.text(HomePlayDialog.soloTitle), findsOneWidget);
    expect(find.text(HomePlayDialog.aiTitle), findsOneWidget);
  });

  for (final (title, mode) in [
    (HomePlayDialog.soloTitle, HomePlayMode.solo),
    (HomePlayDialog.aiTitle, HomePlayMode.ai),
  ]) {
    testWidgets('tapping «$title» picks $mode and closes', (tester) async {
      HomePlayMode? picked;
      await _open(tester, (m) => picked = m);
      await tester.tap(find.text(title));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(picked, mode);
      expect(find.text(HomePlayDialog.title), findsNothing);
    });
  }

  testWidgets('✕ closes with no choice', (tester) async {
    var called = false;
    HomePlayMode? picked;
    await _open(tester, (m) {
      called = true;
      picked = m;
    });
    await tester.tap(find.bySemanticsLabel('بستن').last);
    await tester.pump(const Duration(milliseconds: 700));
    expect(called, isTrue);
    expect(picked, isNull);
  });

  testWidgets('renders in the dark theme', (tester) async {
    await _open(tester, (_) {}, brightness: Brightness.dark);
    expect(find.text(HomePlayDialog.soloTitle), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
