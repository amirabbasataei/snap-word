import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/home/view/widgets/home_view.dart';

import '../../helpers/z_test_app.dart';

/// Whole-Home goldens (reduced motion → fully static): they pin the HUD pills
/// (coins, streak), the level badge and the «ادامهٔ بازی» resume chip so the
/// shared chunky-pill refactor can be compared pixel for pixel.
void main() {
  setUpAll(loadVazirmatn);

  // The 320dp case pins the shrunk leading cluster next to the bell + gear.
  for (final (brightness, size, suffix) in [
    (Brightness.light, const Size(393, 852), ''),
    (Brightness.dark, const Size(393, 852), ''),
    (Brightness.dark, const Size(320, 640), '_320'),
  ]) {
    testWidgets('golden home hud + resume chip ${brightness.name}$suffix', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      void noop() {}
      await tester.pumpWidget(
        RepaintBoundary(
          key: const Key('golden'),
          child: Stack(
            textDirection: TextDirection.ltr,
            children: [
              zTestApp(
                Builder(
                  builder:
                      (context) => MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          disableAnimations: true,
                          padding: const EdgeInsets.only(bottom: 100),
                        ),
                        child: HomeView(
                          data: HomeViewData(
                            coins: 1240,
                            streak: 12,
                            level: 9,
                            xpInLevel: 2220,
                            xpForNext: 9000,
                            unclaimedRewards: 1,
                            pendingMessages: 3,
                            hasActiveMatch: true,
                            // The no-count subtitle of the online button
                            // overflows by 0.6dp at 320 (todo.md § 3), which
                            // is not what this golden pins.
                            onlineCount: suffix.isEmpty ? null : 3401,
                          ),
                          onPlay: noop,
                          onTournament: noop,
                          onOnline: noop,
                          onDaily: noop,
                          onChest: noop,
                          onCoins: noop,
                          onMessages: noop,
                          onSettings: noop,
                          onLevel: noop,
                          onResume: noop,
                        ),
                      ),
                ),
                brightness: brightness,
              ),
              // The ribbon's live Iran-midnight countdown is the only moving
              // part of a static Home; cover it so the golden is stable.
              const Positioned(
                left: 150,
                top: 228,
                width: 95,
                height: 26,
                child: ColoredBox(color: Color(0xFF808080)),
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await expectLater(
        find.byKey(const Key('golden')),
        matchesGoldenFile('goldens/home_hud_${brightness.name}$suffix.png'),
      );
    });
  }
}
