import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/party/debug/party_debug_screen.dart';

import '../../helpers/z_test_app.dart';

void main() {
  setUpAll(loadVazirmatn);

  // Animations on, so the reverse spin, count down and letter flight all run.
  testWidgets('every debug state builds, in order, without errors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(zTestApp(const PartyDebugScreen()));

    Future<void> run() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
      }
    }

    String name() =>
        tester
            .widget<Text>(find.byKey(const ValueKey('party-debug-state')))
            .data!;

    final seen = <String>[];
    await run();
    while (seen.length < 40) {
      final current = name();
      if (seen.contains(current)) break;
      seen.add(current);
      await tester.tap(find.text('›'));
      await run();
    }
    expect(seen.first, 'race 3');
    expect(seen.last, 'home button');
    expect(seen.length, greaterThan(25));
    await tester.tap(find.text('◐'));
    await run();
  });
}
