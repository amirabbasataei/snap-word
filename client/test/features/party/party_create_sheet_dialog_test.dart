import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/party_create_sheet.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';

import '../../helpers/z_test_app.dart';

/// The create sheet as the app opens it, through `showPartyCreateSheet`, on a
/// phone whose status and gesture bars take real room. `showZDialog` lays its
/// child out below a SafeArea, so the sheet cannot ask `MediaQuery` for those
/// bars: it has to size itself to what is left (owner's device run, 2026-12-14:
/// «بساز» was cut off).
void main() {
  setUpAll(loadVazirmatn);

  const top = 52.0;
  const bottom = 24.0;

  Future<void> open(
    WidgetTester tester,
    Size size,
    List<PartySettings?> result,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.view.padding = const FakeViewPadding(top: top, bottom: bottom);
    tester.view.viewPadding = const FakeViewPadding(top: top, bottom: bottom);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      zTestApp(
        Builder(
          builder:
              (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed:
                        () async =>
                            result.add(await showPartyCreateSheet(context)),
                    child: const Text('open'),
                  ),
                ),
              ),
        ),
        reduceMotion: true,
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  for (final size in const [Size(393, 852), Size(360, 640)]) {
    final tag = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('fits inside the safe area, create reachable, $tag', (
      tester,
    ) async {
      final made = <PartySettings?>[];
      await open(tester, size, made);
      expect(tester.takeException(), isNull);

      // The whole card (outline, padding and bottom edge) is at most 80 %.
      final card = tester.getRect(find.byType(ZDialogCard));
      expect(
        card.height,
        lessThanOrEqualTo(size.height * PartyCreateSheet.maxHeightShare + .01),
      );

      // «بساز» is whole, inside the area the system bars leave, and the dialog's
      // own scroll view has nothing to scroll (it would clip the edge).
      final create = find.ancestor(
        of: find.text(PartyCopy.submit),
        matching: find.byType(ZDialogButton),
      );
      final button = tester.getRect(create);
      expect(button.top, greaterThanOrEqualTo(top));
      expect(button.bottom, lessThanOrEqualTo(size.height - bottom));
      expect(card.top, greaterThanOrEqualTo(top));
      expect(card.bottom, lessThanOrEqualTo(size.height - bottom));
      final outer = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(outer.position.maxScrollExtent, 0);

      // The header (✕) stays put and visible.
      expect(
        tester.getRect(find.bySemanticsLabel('بستن').last).top,
        greaterThanOrEqualTo(top),
      );

      // Pressing it, without scrolling anything, creates the room.
      await tester.tap(find.text(PartyCopy.submit));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(made, hasLength(1));
      expect(made.single, isNotNull);
    });

    testWidgets('only the fields scroll, down to the last rule, $tag', (
      tester,
    ) async {
      await open(tester, size, []);

      final fields = find.byType(Scrollable).at(1);
      final last = find.text(PartyCopy.rule(PartyRuleKind.plus));
      await tester.scrollUntilVisible(last, 120, scrollable: fields);
      await tester.pump();

      final create = tester.getRect(
        find.ancestor(
          of: find.text(PartyCopy.submit),
          matching: find.byType(ZDialogButton),
        ),
      );
      final row = tester.getRect(last);
      // Reached, and above the fixed button rather than under it.
      expect(row.bottom, lessThanOrEqualTo(create.top));
      expect(row.top, greaterThanOrEqualTo(top));
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        0,
        reason: 'the dialog itself did not move',
      );
    });
  }
}
