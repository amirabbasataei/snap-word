import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/game/view/widgets/z_taunt_tray.dart';

import '../../helpers/eitaa_build.dart';
import '../../helpers/z_test_app.dart';

void main() {
  Future<void> show(WidgetTester t) => t.pumpWidget(
    zTestApp(
      ZChatButtons(
        premium: true,
        messageMode: false,
        onTaunt: () {},
        onMessage: () {},
      ),
    ),
  );

  testWidgets('preset taunts and the player\'s own message', (t) async {
    await show(t);
    expect(find.byType(ZTauntButton), findsOneWidget);
    expect(find.byType(ZMessageButton), findsOneWidget);
  });

  testWidgets('Eitaa build: preset taunts only', (t) async {
    asEitaaBuild();
    await show(t);
    expect(find.byType(ZTauntButton), findsOneWidget);
    expect(find.byType(ZMessageButton), findsNothing);
  });
}
