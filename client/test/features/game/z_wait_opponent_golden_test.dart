import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/game/view/widgets/z_wait_opponent.dart';

import '../../helpers/z_test_app.dart';

/// Canvas `ZWaitOpp` (Zanjir turn 22): 22a waiting (28 of 30 s), 22b the last
/// 10 s, 22c the opponent joined, 22d timed out; 22a / 22c / 22d also dark.
/// 396×812 at 2×, the artboard without the status and gesture bars. The canvas
/// draws a 30 s wait; the app's is `GameConstants.roomWaitTimeoutSec`, so the
/// ring fraction here is 28/30 like the artboard.
void main() {
  setUpAll(loadVazirmatn);

  Future<void> shoot(
    WidgetTester tester,
    String name, {
    required ZWaitPhase phase,
    int left = 28,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = const Size(792, 1624);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      zTestApp(
        ZWaitOpponentView(
          phase: phase,
          secondsLeft: left,
          totalSeconds: 30,
          myName: 'آرش',
          opponentName: 'سارا',
          onCancel: () {},
          onStart: () {},
          onWaitMore: () {},
        ),
        brightness: brightness,
        reduceMotion: true,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/z_wait_$name.png'),
    );
  }

  testWidgets(
    '22aL waiting',
    (t) => shoot(t, '22aL', phase: ZWaitPhase.waiting),
  );
  testWidgets(
    '22bL waiting, last seconds',
    (t) => shoot(t, '22bL', phase: ZWaitPhase.waiting, left: 6),
  );
  testWidgets('22cL found', (t) => shoot(t, '22cL', phase: ZWaitPhase.found));
  testWidgets(
    '22dL timeout',
    (t) => shoot(t, '22dL', phase: ZWaitPhase.timeout, left: 0),
  );
  testWidgets(
    '22aD waiting dark',
    (t) => shoot(
      t,
      '22aD',
      phase: ZWaitPhase.waiting,
      brightness: Brightness.dark,
    ),
  );
  testWidgets(
    '22cD found dark',
    (t) =>
        shoot(t, '22cD', phase: ZWaitPhase.found, brightness: Brightness.dark),
  );
  testWidgets(
    '22dD timeout dark',
    (t) => shoot(
      t,
      '22dD',
      phase: ZWaitPhase.timeout,
      left: 0,
      brightness: Brightness.dark,
    ),
  );
}
