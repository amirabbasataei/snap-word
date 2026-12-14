import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/z_test_app.dart';

/// The two phones every group room golden is shot on.
const partyPhones = {'393x852': Size(393, 852), '360x640': Size(360, 640)};

/// Light and dark × both phones: one test each. [build] returns the screen.
///
/// [motion] leaves animations on (and then [after] drives them); otherwise the
/// app runs with reduced motion, which also stills every idle loop.
void partyGoldens(
  String name,
  Widget Function() build, {
  Future<void> Function(WidgetTester tester, Widget Function(Widget) wrap)?
  after,
  bool motion = false,
}) {
  for (final phone in partyPhones.entries) {
    for (final brightness in Brightness.values) {
      testWidgets('$name, ${phone.key} ${brightness.name}', (tester) async {
        tester.view.physicalSize = phone.value * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        Widget wrap(Widget child) => zTestApp(
          child,
          brightness: brightness,
          reduceMotion: !motion,
        );
        await tester.pumpWidget(wrap(build()));
        await settlePartyPictures(tester);
        if (after != null) await after(tester, wrap);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/${name}_${phone.key}_${brightness.name}.png',
          ),
        );
      });
    }
  }
}

/// Lets the inline SVGs decode and implicit animations finish.
Future<void> settlePartyPictures(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 2));
}
